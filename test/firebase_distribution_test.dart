import 'dart:io';

import 'package:flautima/models/build_options.dart';
import 'package:flautima/models/environment_profile.dart';
import 'package:flautima/models/firebase_release.dart';
import 'package:flautima/models/project_config.dart';
import 'package:flautima/services/build_service.dart';
import 'package:flautima/services/credential_service.dart';
import 'package:flautima/services/firebase_config.dart';
import 'package:flautima/services/keychain_service.dart';
import 'package:flautima/services/log_service.dart';
import 'package:flautima/services/preflight_service.dart';
import 'package:flautima/services/shell_env.dart';
import 'package:flutter_test/flutter_test.dart';

const _privateKey = '-----BEGIN PRIVATE KEY-----\nNOTAREALKEY0123456789ABCDEF\n-----END PRIVATE KEY-----\n';
const _keyJson = '{"type":"service_account","client_email":"ci@example.iam.gserviceaccount.com",'
    '"private_key":"-----BEGIN PRIVATE KEY-----\\nNOTAREALKEY0123456789ABCDEF\\n-----END PRIVATE KEY-----\\n"}';

void main() {
  late Directory root;
  late Directory project;
  late Directory bin;

  void write(String path, String content) {
    final file = File('${project.path}/$path')..createSync(recursive: true);
    file.writeAsStringSync(content);
  }

  String googleServices(Map<String, String> apps) =>
      '{"client":[${apps.entries.map((e) => '{"client_info":{"mobilesdk_app_id":"${e.value}",'
          '"android_client_info":{"package_name":"${e.key}"}}}').join(',')}]}';

  String plist(String bundle, String appId) => '<plist><dict>\n'
      '<key>BUNDLE_ID</key>\n<string>$bundle</string>\n'
      '<key>GOOGLE_APP_ID</key>\n<string>$appId</string>\n'
      '</dict></plist>';

  /// A stand-in CLI that records what it was called with.
  void fakeTool(String name, String body) {
    final file = File('${bin.path}/$name')..writeAsStringSync('#!/bin/sh\n$body\n');
    Process.runSync('/bin/chmod', ['755', file.path]);
  }

  String calls(String name) {
    final file = File('${root.path}/$name.calls');
    return file.existsSync() ? file.readAsStringSync() : '';
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('flautima_firebase_');
    project = Directory('${root.path}/app')..createSync();
    bin = Directory('${root.path}/bin')..createSync();
    write('android/app/google-services.json', googleServices({'com.example.app': '1:1:android:aaa'}));
    write('ios/Runner/GoogleService-Info.plist', plist('com.example.app', '1:1:ios:bbb'));

    fakeTool('flutter', '''
echo "\$@" >> "${root.path}/flutter.calls"
case "\$2" in
  apk) mkdir -p build/app/outputs/flutter-apk; echo apk > build/app/outputs/flutter-apk/app-release.apk ;;
  appbundle) mkdir -p build/app/outputs/bundle/release; echo aab > build/app/outputs/bundle/release/app-release.aab ;;
  ipa) mkdir -p build/ios/ipa; echo ipa > build/ios/ipa/app.ipa ;;
esac''');
    fakeTool('firebase', '''
if [ "\$1" = "login:list" ]; then cat "${root.path}/login" 2>/dev/null; exit 0; fi
{
  echo "args=\$*"
  echo "key=\$GOOGLE_APPLICATION_CREDENTIALS"
  echo "config=\$XDG_CONFIG_HOME"
  echo "token=[\$FIREBASE_TOKEN]"
  while [ \$# -gt 0 ]; do
    if [ "\$1" = "--release-notes-file" ]; then echo "notes=\$(cat "\$2")"; fi
    shift
  done
} >> "${root.path}/firebase.calls"
if [ -f "${root.path}/fail" ]; then
  echo "uploaded new release 1.0.0 (1) successfully!"
  echo "Error: failed to distribute to testers/groups: invalid groups"
  exit 1
fi''');
    ShellEnvironment.overrideForTest({
      'PATH': '${bin.path}:/usr/bin:/bin',
      'HOME': root.path,
      'FIREBASE_TOKEN': 'stale-token',
    });
  });

  tearDown(() {
    ShellEnvironment.resetCache();
    root.deleteSync(recursive: true);
  });

  ProjectConfig config() => ProjectConfig.create(name: 'app', path: project.path);

  const env = EnvironmentProfile(
    id: 'staging',
    label: 'Staging',
    androidPackageName: 'com.example.app',
    iosBundleId: 'com.example.app',
  );

  Future<RunOutcome> distribute(
    FirebaseRelease release, {
    KeychainBackend? keychain,
    ProjectConfig? target,
    BuildOptions options = const BuildOptions(mode: 'debug', splitPerAbi: true),
    List<String>? lines,
  }) async {
    final session = await LogService.createBuildLog('firebase-test');
    final outcome = await BuildService(
      credentials: CredentialService(keychain: keychain ?? InMemoryKeychain()),
    ).firebaseBuildAndDistribute(
      project: target ?? config(),
      env: env,
      options: options,
      release: release,
      log: session,
      onLine: (line) => lines?.add(line.text),
    );
    await session.close();
    return outcome;
  }

  group('app detection', () {
    test('matches the app by package name and bundle identifier', () {
      expect(FirebaseConfig.androidAppId(project.path, 'com.example.app'), '1:1:android:aaa');
      expect(FirebaseConfig.iosAppId(project.path, 'com.example.app'), '1:1:ios:bbb');
      expect(FirebaseConfig.androidAppId(project.path, 'com.other'), isNull);
      expect(FirebaseConfig.iosAppId(project.path, 'com.other'), isNull);
      expect(FirebaseConfig.androidAppId(project.path, ''), isNull);
    });

    test('prefers the flavor folder and ignores build output', () {
      write('android/app/src/staging/google-services.json',
          googleServices({'com.example.app': '1:1:android:staging'}));
      write('ios/config/staging/GoogleService-Info.plist', plist('com.example.app', '1:1:ios:staging'));
      write('ios/Pods/x/GoogleService-Info.plist', plist('com.example.pod', '1:1:ios:pod'));

      expect(FirebaseConfig.androidAppId(project.path, 'com.example.app', flavor: 'staging'),
          '1:1:android:staging');
      expect(FirebaseConfig.iosAppId(project.path, 'com.example.app', flavor: 'staging'),
          '1:1:ios:staging');
      expect(FirebaseConfig.androidAppId(project.path, 'com.example.app'), '1:1:android:aaa');
      expect(FirebaseConfig.iosAppId(project.path, 'com.example.pod'), isNull);
    });

    test('reads only the recipient keys from .env', () {
      write('.env', 'SECRET=x\nFIREBASE_DISTRIBUTION_GROUPS="qa-team, devs"\n'
          'export FIREBASE_DISTRIBUTION_TESTERS=a@example.com\n');
      final recipients = FirebaseConfig.envRecipients(project.path);
      expect(recipients.groups, 'qa-team, devs');
      expect(recipients.testers, 'a@example.com');
    });
  });

  test('recipient lists are split and validated', () {
    expect(FirebaseRelease.parseList(' qa-team, devs;\n qa-team,'), ['qa-team', 'devs']);
    expect(FirebaseRelease.validate(groups: ['qa-team'], testers: ['a@example.com']), isNull);
    expect(FirebaseRelease.validate(groups: ['QA Team'], testers: []), isNotNull);
    expect(FirebaseRelease.validate(groups: [], testers: ['not-an-email']), isNotNull);
  });

  test('builds a release APK and sends it with the CLI account', () async {
    final outcome = await distribute(const FirebaseRelease(groups: ['qa-team']));

    expect(outcome.success, isTrue);
    expect(calls('flutter'), 'build apk --release\n');
    final upload = calls('firebase');
    expect(upload, contains('appdistribution:distribute'));
    expect(upload, contains('app-release.apk --app 1:1:android:aaa --groups qa-team --non-interactive'));
    // The signed-in account is used: no key and the normal config folder.
    expect(upload, contains('key=\n'));
    expect(upload, contains('config=\n'));
  });

  test('a stored key is isolated from the CLI account and removed afterwards', () async {
    final keychain = InMemoryKeychain();
    final target = config();
    await CredentialService(keychain: keychain).saveFirebaseJson(target.id, _keyJson);
    final lines = <String>[];

    final outcome = await distribute(
      const FirebaseRelease(testers: ['a@example.com'], releaseNotes: 'Fixed login'),
      keychain: keychain,
      target: target,
      lines: lines,
    );

    expect(outcome.success, isTrue);
    final upload = calls('firebase');
    final keyPath = RegExp(r'key=(.+)').firstMatch(upload)!.group(1)!;
    expect(keyPath, endsWith('/firebase-service-account.json'));
    expect(upload, contains('config=${File(keyPath).parent.path}/config'));
    expect(upload, contains('token=[]'));
    expect(upload, contains('notes=Fixed login'));
    expect(File(keyPath).parent.existsSync(), isFalse);
    expect(lines.join('\n'), isNot(contains(_privateKey.split('\n')[1])));
  });

  test('builds AAB and ad hoc IPA when chosen', () async {
    expect((await distribute(const FirebaseRelease(androidArtifact: 'aab'))).success, isTrue);
    expect((await distribute(const FirebaseRelease(platform: 'ios'))).success, isTrue);

    expect(calls('flutter'), contains('build appbundle --release'));
    expect(calls('flutter'), contains('build ipa --release --export-method=ad-hoc'));
    expect(calls('firebase'), contains('app.ipa --app 1:1:ios:bbb --non-interactive'));
  });

  test('does not build when the Firebase app is unknown', () async {
    File('${project.path}/android/app/google-services.json').deleteSync();
    final outcome = await distribute(const FirebaseRelease());

    expect(outcome.success, isFalse);
    expect(outcome.errorHeadline, 'Firebase app not detected');
    expect(calls('flutter'), isEmpty);
  });

  test('says when the upload worked but the testers were not added', () async {
    File('${root.path}/fail').writeAsStringSync('');
    final outcome = await distribute(const FirebaseRelease(groups: ['nope']));

    expect(outcome.success, isFalse);
    expect(outcome.errorHeadline, 'Uploaded, but not sent to testers');
    expect(outcome.errorSuggestion, contains('group aliases'));
  });

  test('preflight needs a sign-in or a stored key', () async {
    final keychain = InMemoryKeychain();
    final preflight = PreflightService(credentials: CredentialService(keychain: keychain));
    final target = config();

    var issues = await preflight.blockersForFirebase(target, env, FirebaseRelease.android);
    expect(issues.single, contains('firebase login'));

    File('${root.path}/login').writeAsStringSync('Logged in as someone@example.com');
    expect(await preflight.blockersForFirebase(target, env, FirebaseRelease.android), isEmpty);

    File('${root.path}/login').deleteSync();
    await CredentialService(keychain: keychain).saveFirebaseJson(target.id, _keyJson);
    expect(await preflight.blockersForFirebase(target, env, FirebaseRelease.ios), isEmpty);
  });
}
