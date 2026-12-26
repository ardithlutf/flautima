import 'dart:io';

import 'package:flautima/models/build_options.dart';
import 'package:flautima/models/environment_profile.dart';
import 'package:flautima/models/project_config.dart';
import 'package:flautima/services/command_builder.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  ProjectConfig project({String? pinned}) => ProjectConfig(
        id: 'p1',
        name: 'demo',
        path: '/tmp/demo',
        pinnedFlutterVersion: pinned,
        environments: EnvironmentProfile.defaults(),
      );

  const staging = EnvironmentProfile(
    id: 'staging',
    label: 'Staging',
    flavor: 'staging',
    target: 'lib/main_staging.dart',
    dartDefineFile: 'config/staging.json',
    androidPackageName: 'com.example.demo.staging',
    iosBundleId: 'com.example.demo.staging',
    keychainCredentialRef: 'com.flautima.signing.staging',
  );

  test('useFvmFor requires both fvm and a pinned version', () {
    expect(CommandBuilder.useFvmFor(project(pinned: '3.24.5'), fvmAvailable: true), isTrue);
    expect(CommandBuilder.useFvmFor(project(pinned: '3.24.5'), fvmAvailable: false), isFalse);
    expect(CommandBuilder.useFvmFor(project(), fvmAvailable: true), isFalse);
  });

  test('apkBuild builds the expected flutter command', () {
    const options = BuildOptions(
      mode: 'release',
      splitPerAbi: true,
      obfuscate: true,
      splitDebugInfoPath: 'build/symbols',
      dartDefineOverrides: {'API_URL': 'https://staging.example.com'},
    );
    final spec = CommandBuilder.apkBuild(
      project: project(),
      env: staging,
      options: options,
      useFvm: false,
    );
    expect(spec.executable, 'flutter');
    expect(spec.workingDirectory, '/tmp/demo');
    expect(spec.arguments, [
      'build',
      'apk',
      '--release',
      '--flavor=staging',
      '--target=lib/main_staging.dart',
      '--dart-define-from-file=config/staging.json',
      '--dart-define=API_URL=https://staging.example.com',
      '--split-per-abi',
      '--obfuscate',
      '--split-debug-info=build/symbols',
    ]);
  });

  test('apkBuild via fvm prefixes the flutter subcommand', () {
    final spec = CommandBuilder.apkBuild(
      project: project(pinned: '3.24.5'),
      env: const EnvironmentProfile(id: 'development', label: 'Development'),
      options: const BuildOptions(mode: 'debug'),
      useFvm: true,
    );
    expect(spec.executable, 'fvm');
    expect(spec.arguments, ['flutter', 'build', 'apk', '--debug']);
  });

  test('unknown modes fall back to release', () {
    final spec = CommandBuilder.apkBuild(
      project: project(),
      env: const EnvironmentProfile(id: 'development', label: 'Development'),
      options: const BuildOptions(mode: 'bogus'),
      useFvm: false,
    );
    expect(spec.arguments, contains('--release'));
    expect(spec.arguments, isNot(contains('--bogus')));
  });

  test('appBundleBuild and ipaBuild use the release pipeline', () {
    final aab = CommandBuilder.appBundleBuild(
      project: project(),
      env: staging,
      options: const BuildOptions(),
      useFvm: false,
    );
    expect(aab.arguments, [
      'build',
      'appbundle',
      '--release',
      '--flavor=staging',
      '--target=lib/main_staging.dart',
      '--dart-define-from-file=config/staging.json',
    ]);

    final ipa = CommandBuilder.ipaBuild(
      project: project(),
      env: staging,
      options: const BuildOptions(),
      useFvm: false,
    );
    expect(ipa.arguments.take(4), ['build', 'ipa', '--release', '--export-method=app-store']);
  });

  test('androidUpload emits one supply command per track reusing the aab', () {
    final commands = CommandBuilder.androidUpload(
      project: project(),
      env: staging,
      artifactPath: '/tmp/demo/build/app/outputs/bundle/release/app-release.aab',
      tracks: ['internal', 'beta'],
      jsonKeyPath: '/tmp/key.json',
      bundleExec: false,
    );
    expect(commands, hasLength(2));
    for (final spec in commands) {
      expect(spec.executable, 'fastlane');
      expect(spec.workingDirectory, '/tmp/demo');
      expect(spec.arguments.first, 'supply');
      expect(spec.arguments, contains('--aab'));
      expect(spec.arguments, contains('/tmp/key.json'));
      expect(spec.arguments, contains('com.example.demo.staging'));
      expect(spec.arguments, contains('--skip_upload_metadata'));
    }
    expect(commands[0].arguments[commands[0].arguments.indexOf('--track') + 1], 'internal');
    expect(commands[1].arguments[commands[1].arguments.indexOf('--track') + 1], 'beta');
  });

  test('androidUpload wraps fastlane in bundle exec when a Gemfile is present', () {
    final commands = CommandBuilder.androidUpload(
      project: project(),
      env: staging,
      artifactPath: '/tmp/app.aab',
      tracks: ['production'],
      jsonKeyPath: '/tmp/key.json',
      bundleExec: true,
    );
    expect(commands.single.executable, 'bundle');
    expect(commands.single.arguments.take(3), ['exec', 'fastlane', 'supply']);
  });

  test('iosPilotUpload and altoolUpload argument vectors', () {
    final pilot = CommandBuilder.iosPilotUpload(
      project: project(),
      ipaPath: '/tmp/app.ipa',
      apiKeyJsonPath: '/tmp/api_key.json',
      bundleExec: false,
    );
    expect(pilot.executable, 'fastlane');
    expect(pilot.arguments, [
      'pilot',
      'upload',
      '-i',
      '/tmp/app.ipa',
      '--api_key_path',
      '/tmp/api_key.json',
      '--skip_waiting_for_build_processing',
      'true',
    ]);

    final altool = CommandBuilder.altoolUpload(
      ipaPath: '/tmp/app.ipa',
      keyId: 'KEY123',
      issuerId: 'ISSUER',
      workingDirectory: '/tmp/work',
    );
    expect(altool.executable, 'xcrun');
    expect(altool.arguments, [
      'altool',
      '--upload-app',
      '-f',
      '/tmp/app.ipa',
      '-t',
      'ios',
      '--apiKey',
      'KEY123',
      '--apiIssuer',
      'ISSUER',
    ]);
    expect(altool.workingDirectory, '/tmp/work');
  });

  test('usesBundler detects a Gemfile', () {
    final temp = Directory.systemTemp.createTempSync('flautima_gem_');
    addTearDown(() => temp.deleteSync(recursive: true));
    expect(CommandBuilder.usesBundler(temp.path), isFalse);
    File('${temp.path}/Gemfile').writeAsStringSync('source "https://rubygems.org"\n');
    expect(CommandBuilder.usesBundler(temp.path), isTrue);
  });

  test('shellQuote quotes unsafe values', () {
    expect(shellQuote('build'), 'build');
    expect(shellQuote('--flavor=staging'), '--flavor=staging');
    expect(shellQuote('hello world'), "'hello world'");
    expect(shellQuote("it's"), "'it'\\''s'");
    expect(shellQuote(''), "''");
  });
}
