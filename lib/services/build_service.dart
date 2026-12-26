import 'dart:convert';
import 'dart:io';

import '../core/app_paths.dart';
import '../models/build_options.dart';
import '../models/build_record.dart';
import '../models/environment_profile.dart';
import '../models/firebase_release.dart';
import '../models/models.dart';
import '../models/project_config.dart';
import '../util/format.dart';
import 'asc_verifier.dart';
import 'command_builder.dart';
import 'credential_service.dart';
import 'error_mapper.dart';
import 'firebase_config.dart';
import 'log_service.dart';
import 'process_runner.dart';
import 'secret_files.dart';
import 'shell_env.dart';

typedef LogSink = void Function(LogLine line);

/// Cancellation token shared by the UI / headless runner and the pipeline.
class RunControl {
  bool _cancelled = false;
  ProcessHandle? _current;
  final List<void Function()> _listeners = [];

  bool get cancelled => _cancelled;

  void attach(ProcessHandle handle) {
    _current = handle;
    if (_cancelled) handle.cancel();
  }

  /// Calls [listener] on cancellation, at once if already cancelled.
  void onCancel(void Function() listener) {
    if (_cancelled) {
      listener();
    } else {
      _listeners.add(listener);
    }
  }

  void cancel() {
    _cancelled = true;
    _current?.cancel();
    final listeners = List.of(_listeners);
    _listeners.clear();
    for (final listener in listeners) {
      listener();
    }
  }
}

class RunOutcome {
  final bool success;
  final bool cancelled;
  final int exitCode;
  final String? errorHeadline;
  final String? errorSuggestion;
  final List<String> artifacts;
  final Duration duration;
  final Map<String, String> meta;

  const RunOutcome({
    required this.success,
    required this.cancelled,
    required this.exitCode,
    this.errorHeadline,
    this.errorSuggestion,
    this.artifacts = const [],
    required this.duration,
    this.meta = const {},
  });

  String get status {
    if (cancelled) return RunStatus.cancelled;
    return success ? RunStatus.success : RunStatus.failed;
  }
}

class _Pipeline {
  _Pipeline({required this.log, this.onLine, this.control, this.secrets = const []});

  final LogSession log;
  final LogSink? onLine;
  final RunControl? control;
  final List<String> secrets;

  void emit(String text, {String stream = 'system'}) {
    final masked = LogService.maskSecrets(text, secrets);
    log.write(masked);
    onLine?.call(LogLine(masked, stream: stream));
  }

  Future<ProcessOutcome> exec(
    CommandSpec spec, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    if (control?.cancelled ?? false) {
      return ProcessOutcome(
        exitCode: -1,
        stdout: '',
        stderr: '',
        timedOut: false,
        cancelled: true,
        duration: Duration.zero,
      );
    }
    emit('\$ ${spec.display}');
    final handle = await ProcessRunner.start(
      spec.executable,
      spec.arguments,
      workingDirectory: spec.workingDirectory,
      extraEnvironment: environment,
      onLine: (line) {
        final masked = LogService.maskSecrets(line.text, secrets);
        log.write(masked);
        onLine?.call(LogLine(masked, stream: line.stream));
      },
      timeout: timeout,
    );
    control?.attach(handle);
    final outcome = await handle.outcome;
    if (outcome.cancelled || outcome.timedOut) {
      emit(outcome.timedOut ? '⏱ Command timed out.' : '⏹ Cancelled by user.');
    } else {
      emit('↳ exit code ${outcome.exitCode}');
    }
    return outcome;
  }
}

/// Runs Flutter builds and store uploads with live streaming, cancellation,
/// credential materialization and per-project locking.
class BuildService {
  BuildService({CredentialService? credentials}) : credentials = credentials ?? CredentialService();

  final CredentialService credentials;

  /// Lets Gradle daemons exit after 15 idle minutes instead of 3 hours, so
  /// parallel builds do not keep their memory all day. An idle timeout set in
  /// the user's own `gradle.properties` is respected.
  static Future<Map<String, String>?> gradleEnvironment(String projectPath) async {
    for (final path in [
      '$projectPath/android/gradle.properties',
      '${AppPaths.home}/.gradle/gradle.properties',
    ]) {
      try {
        final file = File(path);
        if (await file.exists() &&
            (await file.readAsString()).contains('org.gradle.daemon.idletimeout')) {
          return null;
        }
      } catch (_) {}
    }
    final current = (await ShellEnvironment.resolve())['GRADLE_OPTS'] ?? '';
    return {'GRADLE_OPTS': '$current -Dorg.gradle.daemon.idletimeout=900000'.trim()};
  }

  Future<bool> _useFvm(ProjectConfig project) async {
    final fvmAvailable = await ShellEnvironment.findExecutable('fvm') != null;
    return CommandBuilder.useFvmFor(project, fvmAvailable: fvmAvailable);
  }

  RunOutcome _finish(
    ProcessOutcome outcome,
    List<String> artifacts,
    Stopwatch stopwatch,
    _Pipeline pipeline, {
    Map<String, String> meta = const {},
  }) {
    String? headline;
    String? suggestion;
    if (!outcome.success && !outcome.cancelled) {
      final error = ErrorMapper.analyze(outcome.output);
      headline = error?.headline;
      suggestion = error?.suggestion;
      if (outcome.timedOut) {
        headline ??= 'Command timed out';
        suggestion ??= 'Check the log for details and try again.';
      }
    }
    if (outcome.success) {
      pipeline.emit('✓ Finished in ${formatDuration(stopwatch.elapsed)}');
    }
    return RunOutcome(
      success: outcome.success,
      cancelled: outcome.cancelled,
      exitCode: outcome.exitCode,
      errorHeadline: headline,
      errorSuggestion: suggestion,
      artifacts: artifacts,
      duration: stopwatch.elapsed,
      meta: meta,
    );
  }

  /// AUT-1: `flutter build apk` with the configured options.
  Future<RunOutcome> buildApk({
    required ProjectConfig project,
    required EnvironmentProfile env,
    required BuildOptions options,
    required LogSession log,
    LogSink? onLine,
    RunControl? control,
  }) async {
    final stopwatch = Stopwatch()..start();
    final startedAt = DateTime.now();
    final pipeline = _Pipeline(log: log, onLine: onLine, control: control);
    final useFvm = await _useFvm(project);
    pipeline.emit('Flautima · Build APK · ${env.label} (${options.summary})');
    final spec = CommandBuilder.apkBuild(
      project: project,
      env: env,
      options: options,
      useFvm: useFvm,
    );
    final outcome = await pipeline.exec(
      spec,
      timeout: const Duration(minutes: 60),
      environment: await gradleEnvironment(project.path),
    );
    final artifacts =
        outcome.success ? await Artifacts.apk(project.path, since: startedAt) : <String>[];
    if (outcome.success && artifacts.isEmpty) {
      pipeline.emit('⚠ Build succeeded but no .apk was found under build/app/outputs/flutter-apk.');
    }
    for (final artifact in artifacts) {
      pipeline.emit('▸ Artifact: ${AppPaths.pretty(artifact)}');
    }
    return _finish(outcome, artifacts, stopwatch, pipeline, meta: {'mode': options.mode});
  }

  /// AUT-2: build one signed .aab and publish it to each selected Play track.
  Future<RunOutcome> androidBuildAndUpload({
    required ProjectConfig project,
    required EnvironmentProfile env,
    required BuildOptions options,
    required List<String> tracks,
    required LogSession log,
    LogSink? onLine,
    RunControl? control,
  }) async {
    final stopwatch = Stopwatch()..start();
    final startedAt = DateTime.now();
    final playJson = await credentials.loadPlayJson(project.id);
    final secrets = playJson == null ? const <String>[] : secretsFromPlayJson(playJson);
    final pipeline = _Pipeline(log: log, onLine: onLine, control: control, secrets: secrets);

    if (playJson == null) {
      pipeline.emit('✗ Google Play service account JSON is not stored in the Keychain.');
      return RunOutcome(
        success: false,
        cancelled: false,
        exitCode: 1,
        errorHeadline: 'Google Play credentials missing',
        errorSuggestion: 'Add the service account JSON under Settings → Credentials.',
        duration: stopwatch.elapsed,
      );
    }
    if (env.androidPackageName.trim().isEmpty) {
      pipeline.emit('✗ No Android applicationId detected for ${env.label}.');
      return RunOutcome(
        success: false,
        cancelled: false,
        exitCode: 1,
        errorHeadline: 'Android package name missing',
        errorSuggestion: 'Check android/app/build.gradle(.kts) and the environment flavor.',
        duration: stopwatch.elapsed,
      );
    }

    final useFvm = await _useFvm(project);
    pipeline.emit('Flautima · Build & Upload Android · ${env.label} → ${tracks.join(', ')}');
    pipeline.emit('▸ Step 1/2 · Building app bundle (.aab)');
    final buildSpec = CommandBuilder.appBundleBuild(
      project: project,
      env: env,
      options: options,
      useFvm: useFvm,
    );
    final buildOutcome = await pipeline.exec(
      buildSpec,
      timeout: const Duration(minutes: 60),
      environment: await gradleEnvironment(project.path),
    );
    if (!buildOutcome.success) return _finish(buildOutcome, const [], stopwatch, pipeline);

    final aab = await Artifacts.bundle(project.path, since: startedAt);
    if (aab == null) {
      pipeline.emit('✗ No .aab artifact found under build/app/outputs/bundle after the build.');
      return RunOutcome(
        success: false,
        cancelled: false,
        exitCode: 1,
        errorHeadline: 'App bundle not found',
        errorSuggestion: 'Check that build/app/outputs/bundle/release/app-release.aab was produced.',
        duration: stopwatch.elapsed,
      );
    }
    pipeline.emit('▸ Artifact: ${AppPaths.pretty(aab)}');
    pipeline.emit('▸ Step 2/2 · Uploading to Google Play (${tracks.join(', ')})');

    final tempDir = await SecretFiles.materialize({'play-service-account.json': playJson});
    try {
      final jsonKeyPath = '${tempDir.path}/play-service-account.json';
      final commands = CommandBuilder.androidUpload(
        project: project,
        env: env,
        artifactPath: aab,
        tracks: tracks,
        jsonKeyPath: jsonKeyPath,
        bundleExec: CommandBuilder.usesBundler(project.path),
      );
      final uploaded = <String>[];
      for (var i = 0; i < commands.length; i++) {
        final track = tracks[i];
        pipeline.emit('▸ Track $track (${PlayTrack.label(track)}) · ${i + 1}/${commands.length}');
        final outcome = await pipeline.exec(commands[i], timeout: const Duration(minutes: 30));
        if (!outcome.success) {
          final finished = _finish(outcome, [aab], stopwatch, pipeline, meta: {
            'tracksUploaded': uploaded.join(','),
            'packageName': env.androidPackageName.trim(),
          });
          if (uploaded.isNotEmpty) {
            pipeline.emit('⚠ Uploaded to: ${uploaded.join(', ')} — failed on $track.');
          }
          return finished;
        }
        uploaded.add(track);
      }
      pipeline.emit('✓ Published to Google Play: ${tracks.join(', ')}');
      return RunOutcome(
        success: true,
        cancelled: false,
        exitCode: 0,
        artifacts: [aab],
        duration: stopwatch.elapsed,
        meta: {'tracks': tracks.join(','), 'packageName': env.androidPackageName.trim()},
      );
    } finally {
      await SecretFiles.deleteDirectory(tempDir);
    }
  }

  /// AUT-3: archive + export a signed IPA and submit it to TestFlight.
  Future<RunOutcome> iosBuildAndUpload({
    required ProjectConfig project,
    required EnvironmentProfile env,
    required BuildOptions options,
    required LogSession log,
    LogSink? onLine,
    RunControl? control,
  }) async {
    final stopwatch = Stopwatch()..start();
    final startedAt = DateTime.now();
    final asc = await credentials.loadAsc(project.id);
    final secrets = asc == null ? const <String>[] : secretsFromAsc(asc);
    final pipeline = _Pipeline(log: log, onLine: onLine, control: control, secrets: secrets);

    if (asc == null) {
      pipeline.emit('✗ App Store Connect API key is not stored in the Keychain.');
      return RunOutcome(
        success: false,
        cancelled: false,
        exitCode: 1,
        errorHeadline: 'App Store Connect credentials missing',
        errorSuggestion: 'Add your API key (Key ID, Issuer ID and .p8) under Settings → Credentials.',
        duration: stopwatch.elapsed,
      );
    }

    // Archiving takes minutes, so make sure Apple accepts the key first. Only a
    // refusal blocks the run — an offline Mac still gets to build the IPA.
    final verdict = await AscVerifier.verify(asc);
    if (verdict.rejected) {
      pipeline.emit('✗ ${verdict.message}');
      return RunOutcome(
        success: false,
        cancelled: false,
        exitCode: 1,
        errorHeadline: 'App Store Connect rejected the API key',
        errorSuggestion: verdict.message,
        duration: stopwatch.elapsed,
      );
    }

    final useFvm = await _useFvm(project);
    pipeline.emit('Flautima · Build & Upload iOS (TestFlight) · ${env.label}');
    pipeline.emit('▸ Step 1/2 · Building signed IPA');
    final buildSpec = CommandBuilder.ipaBuild(
      project: project,
      env: env,
      options: options,
      useFvm: useFvm,
    );
    final buildOutcome = await pipeline.exec(buildSpec, timeout: const Duration(minutes: 90));
    if (!buildOutcome.success) return _finish(buildOutcome, const [], stopwatch, pipeline);

    final ipaFiles = await Artifacts.ipa(project.path, since: startedAt);
    if (ipaFiles.isEmpty) {
      pipeline.emit('✗ No .ipa artifact found under build/ios/ipa after the build.');
      return RunOutcome(
        success: false,
        cancelled: false,
        exitCode: 1,
        errorHeadline: 'IPA not found',
        errorSuggestion: 'Confirm code signing is configured; `flutter build ipa` should output build/ios/ipa/*.ipa.',
        duration: stopwatch.elapsed,
      );
    }
    final ipa = ipaFiles.first;
    pipeline.emit('▸ Artifact: ${AppPaths.pretty(ipa)}');
    pipeline.emit('▸ Step 2/2 · Uploading to TestFlight (key ${asc.keyId})');

    final tempDir = await SecretFiles.materialize({asc.fileName: asc.p8Content});
    try {
      final hasFastlane = await ShellEnvironment.findExecutable('fastlane') != null;
      ProcessOutcome uploadOutcome;
      if (hasFastlane) {
        final apiKeyPath = '${tempDir.path}/asc_api_key.json';
        final apiKeyJson = jsonEncode({
          'key_id': asc.keyId,
          'issuer_id': asc.issuerId,
          'key': asc.p8Content,
          'in_house': false,
          'duration': AscVerifier.tokenLifetime.inSeconds,
        });
        await SecretFiles.write(apiKeyPath, apiKeyJson);
        final spec = CommandBuilder.iosPilotUpload(
          project: project,
          ipaPath: ipa,
          apiKeyJsonPath: apiKeyPath,
          bundleExec: CommandBuilder.usesBundler(project.path),
        );
        uploadOutcome = await pipeline.exec(spec, timeout: const Duration(minutes: 45));
      } else {
        // xcrun altool looks for ./private_keys/AuthKey_<id>.p8 in its cwd.
        final keysDir = await Directory('${tempDir.path}/private_keys').create(recursive: true);
        await SecretFiles.write('${keysDir.path}/${asc.fileName}', asc.p8Content);
        final spec = CommandBuilder.altoolUpload(
          ipaPath: ipa,
          keyId: asc.keyId,
          issuerId: asc.issuerId,
          workingDirectory: tempDir.path,
        );
        uploadOutcome = await pipeline.exec(spec, timeout: const Duration(minutes: 45));
      }
      if (!uploadOutcome.success) {
        return _finish(uploadOutcome, [ipa], stopwatch, pipeline, meta: {'keyId': asc.keyId});
      }
      pipeline.emit('✓ Uploaded to TestFlight');
      return RunOutcome(
        success: true,
        cancelled: false,
        exitCode: 0,
        artifacts: [ipa],
        duration: stopwatch.elapsed,
        meta: {'keyId': asc.keyId, 'bundleId': env.iosBundleId.trim()},
      );
    } finally {
      await SecretFiles.deleteDirectory(tempDir);
    }
  }

  /// Builds an installable APK/AAB/IPA and sends it to Firebase App Distribution.
  Future<RunOutcome> firebaseBuildAndDistribute({
    required ProjectConfig project,
    required EnvironmentProfile env,
    required BuildOptions options,
    required FirebaseRelease release,
    required LogSession log,
    LogSink? onLine,
    RunControl? control,
  }) async {
    final stopwatch = Stopwatch()..start();
    final startedAt = DateTime.now();
    final keyJson = await credentials.loadFirebaseJson(project.id);
    final secrets = keyJson == null ? const <String>[] : secretsFromPlayJson(keyJson);
    final pipeline = _Pipeline(log: log, onLine: onLine, control: control, secrets: secrets);

    RunOutcome fail(String line, String headline, String suggestion, [List<String> artifacts = const []]) {
      pipeline.emit('✗ $line');
      return RunOutcome(
        success: false,
        cancelled: false,
        exitCode: 1,
        errorHeadline: headline,
        errorSuggestion: suggestion,
        artifacts: artifacts,
        duration: stopwatch.elapsed,
      );
    }

    final appId = release.isIos
        ? FirebaseConfig.iosAppId(project.path, env.iosBundleId, flavor: env.flavor)
        : FirebaseConfig.androidAppId(project.path, env.androidPackageName, flavor: env.flavor);
    if (appId == null) {
      final file = release.isIos ? 'GoogleService-Info.plist' : 'google-services.json';
      return fail(
        'No Firebase app found for ${env.label} on ${release.platformLabel}.',
        'Firebase app not detected',
        'Download $file for this app from the Firebase console, or run `flutterfire configure`.',
      );
    }

    final useFvm = await _useFvm(project);
    pipeline.emit('Flautima · Firebase App Distribution · ${env.label} · '
        '${release.platformLabel} ${release.artifactLabel}');
    pipeline.emit('▸ Step 1/2 · Building ${release.artifactLabel}');
    // Testers get one installable release build, never a per-ABI split.
    final buildOptions = options.copyWith(mode: 'release', splitPerAbi: false);
    final CommandSpec buildSpec;
    if (release.isIos) {
      buildSpec = CommandBuilder.ipaBuild(
        project: project,
        env: env,
        options: buildOptions,
        useFvm: useFvm,
        exportMethod: release.iosExportMethod,
      );
    } else if (release.androidArtifact == FirebaseRelease.aab) {
      buildSpec = CommandBuilder.appBundleBuild(
        project: project,
        env: env,
        options: buildOptions,
        useFvm: useFvm,
      );
    } else {
      buildSpec = CommandBuilder.apkBuild(
        project: project,
        env: env,
        options: buildOptions,
        useFvm: useFvm,
      );
    }
    final buildOutcome = await pipeline.exec(
      buildSpec,
      timeout: Duration(minutes: release.isIos ? 90 : 60),
      environment: release.isIos ? null : await gradleEnvironment(project.path),
    );
    if (!buildOutcome.success) return _finish(buildOutcome, const [], stopwatch, pipeline);

    final String? artifact;
    if (release.isIos) {
      final files = await Artifacts.ipa(project.path, since: startedAt);
      artifact = files.isEmpty ? null : files.first;
    } else if (release.androidArtifact == FirebaseRelease.aab) {
      artifact = await Artifacts.bundle(project.path, since: startedAt);
    } else {
      final files = await Artifacts.apk(project.path, since: startedAt);
      artifact = files.isEmpty ? null : files.first;
    }
    if (artifact == null) {
      return fail(
        'No ${release.artifactLabel} artifact was found after the build.',
        'Build output not found',
        release.isIos
            ? 'The archive built but was not exported. Check the signing errors above.'
            : 'Check the build log for where Gradle wrote the output.',
      );
    }
    pipeline.emit('▸ Artifact: ${AppPaths.pretty(artifact)}');
    if (control?.cancelled ?? false) {
      return _finish(
        const ProcessOutcome(
          exitCode: -1,
          stdout: '',
          stderr: '',
          timedOut: false,
          cancelled: true,
          duration: Duration.zero,
        ),
        [artifact],
        stopwatch,
        pipeline,
      );
    }

    final recipients = [
      if (release.groups.isNotEmpty) 'groups ${release.groups.join(', ')}',
      if (release.testers.isNotEmpty) '${release.testers.length} tester(s)',
    ].join(' and ');
    pipeline.emit('▸ Step 2/2 · Uploading to Firebase app $appId'
        '${recipients.isEmpty ? ' (no testers selected)' : ' for $recipients'}');
    pipeline.emit(keyJson == null
        ? '▸ Signing in with your Firebase CLI account'
        : '▸ Signing in with the service account stored in Keychain');

    final notes = release.releaseNotes.trim();
    final tempDir = await SecretFiles.materialize({
      'firebase-service-account.json': ?keyJson,
      if (notes.isNotEmpty) 'release-notes.txt': notes,
    });
    try {
      final spec = CommandBuilder.firebaseDistribute(
        project: project,
        artifactPath: artifact,
        appId: appId,
        groups: release.groups,
        testers: release.testers,
        releaseNotesPath: notes.isEmpty ? null : '${tempDir.path}/release-notes.txt',
      );
      final outcome = await pipeline.exec(
        spec,
        timeout: const Duration(minutes: 30),
        environment: keyJson == null
            ? null
            : firebaseKeyEnvironment(tempDir.path),
      );
      final meta = {
        'firebaseAppId': appId,
        if (release.groups.isNotEmpty) 'groups': release.groups.join(','),
      };
      if (!outcome.success) {
        final finished = _finish(outcome, [artifact], stopwatch, pipeline, meta: meta);
        if (!outcome.cancelled && outcome.output.contains('uploaded new release')) {
          return fail(
            'The release is in Firebase, but sending it to testers failed.',
            'Uploaded, but not sent to testers',
            finished.errorSuggestion ??
                'Check the group aliases and tester emails, then add them to the release in the Firebase console.',
            [artifact],
          );
        }
        return finished;
      }
      pipeline.emit('✓ Uploaded to Firebase App Distribution');
      return RunOutcome(
        success: true,
        cancelled: false,
        exitCode: 0,
        artifacts: [artifact],
        duration: stopwatch.elapsed,
        meta: meta,
      );
    } finally {
      await SecretFiles.deleteDirectory(tempDir);
    }
  }

  /// Environment that makes the Firebase CLI use the key in [directory]. A
  /// signed-in CLI account or FIREBASE_TOKEN would otherwise take priority, so
  /// the CLI also gets an empty config folder.
  static Map<String, String> firebaseKeyEnvironment(String directory) => {
        'GOOGLE_APPLICATION_CREDENTIALS': '$directory/firebase-service-account.json',
        'XDG_CONFIG_HOME': '$directory/config',
        'FIREBASE_TOKEN': '',
      };

  // ---- secret helpers ----

  static List<String> secretsFromPlayJson(String json) {
    final secrets = <String>[];
    try {
      final decoded = jsonDecode(json);
      if (decoded is Map) {
        final key = decoded['private_key'];
        if (key is String && key.trim().length >= 8) {
          secrets.add(key);
          final body = key.split('\n').where((line) => !line.startsWith('-----')).join();
          if (body.length >= 16) secrets.add(body);
        }
      }
    } catch (_) {}
    return secrets;
  }

  static List<String> secretsFromAsc(AscCredentials asc) {
    final secrets = <String>[asc.p8Content];
    final body = asc.p8Content.split('\n').where((line) => !line.startsWith('-----')).join();
    if (body.length >= 16) secrets.add(body);
    return secrets;
  }
}
