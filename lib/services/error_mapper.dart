/// Maps raw CLI failures to human-readable, actionable error cards.
class RunError {
  final String headline;
  final String suggestion;
  final String? evidence;

  const RunError({required this.headline, required this.suggestion, this.evidence});
}

class ErrorMapper {
  static final List<_Rule> _rules = [
    _Rule(
      pattern: RegExp(r'Failed to authenticate, have you run', caseSensitive: false),
      headline: 'Firebase sign-in failed',
      suggestion: 'Run `firebase login --reauth` in Terminal, or check the Firebase service account under Settings → Credentials.',
    ),
    _Rule(
      pattern: RegExp(r'App Distribution could not find your app', caseSensitive: false),
      headline: 'Firebase app not found',
      suggestion: 'Check that App Distribution is enabled (open it once in the Firebase console) and that this account can access the project.',
    ),
    _Rule(
      pattern: RegExp(r'not linked to a Google Play|not published in the Google Play|does not exist in Google Play|Internal App Sharing', caseSensitive: false),
      headline: 'This app cannot take AAB files yet',
      suggestion: 'Choose APK, or link the Firebase project to Google Play first.',
    ),
    _Rule(
      pattern: RegExp(r'invalid testers|invalid groups', caseSensitive: false),
      headline: 'Unknown tester or group',
      suggestion: 'Use the group aliases from Firebase console → App Distribution → Testers & Groups.',
    ),
    _Rule(
      pattern: RegExp(r'appdistribution.*(HTTP Error: 403|permission)|HTTP Error: 403.*appdistribution', caseSensitive: false),
      headline: 'No permission to distribute',
      suggestion: 'Give the account the Firebase App Distribution Admin role in this project.',
    ),
    _Rule(
      pattern: RegExp(r'Authentication credentials are missing or invalid|NOT_AUTHORIZED', caseSensitive: false),
      headline: 'App Store Connect rejected the API key',
      suggestion: 'In App Store Connect → Users and Access → Integrations, copy the Key ID and the Issuer ID from the same page (or generate a new key and download its .p8 once), then save them again under Settings → Credentials.',
    ),
    _Rule(
      pattern: RegExp(r'The given object does not exist', caseSensitive: false),
      headline: 'App Store Connect refused the request',
      suggestion: 'Give the API key the App Manager role, and check that the app belongs to the same Apple account as the key.',
    ),
    _Rule(
      pattern: RegExp(r'No suitable application records were found', caseSensitive: false),
      headline: 'No App Store Connect app record found',
      suggestion: 'Check that the Runner bundle identifier matches an app in App Store Connect for this account.',
    ),
    _Rule(
      pattern: RegExp(r'not agreed to the Xcode license|Xcode license', caseSensitive: false),
      headline: 'Xcode license not accepted',
      suggestion: 'Run `sudo xcodebuild -license accept` in Terminal, then retry.',
    ),
    _Rule(
      pattern: RegExp(r'No profiles for|requires a provisioning profile|provisioning profile.*(expired|doesn.t exist)', caseSensitive: false),
      headline: 'Missing or expired provisioning profile',
      suggestion: 'Open ios/Runner.xcworkspace in Xcode → Signing & Capabilities and refresh the provisioning profile.',
    ),
    _Rule(
      pattern: RegExp(r'no identities are available|Code Signing Error|does not contain any identity', caseSensitive: false),
      headline: 'No code signing identity available',
      suggestion: 'Add your Apple Distribution certificate to the login keychain (Xcode → Settings → Accounts → Manage Certificates).',
    ),
    _Rule(
      pattern: RegExp(r'not accepted the license agreements|Android license status unknown|android-licenses', caseSensitive: false),
      headline: 'Android SDK licenses not accepted',
      suggestion: 'Run `flutter doctor --android-licenses` and accept all licenses.',
    ),
    _Rule(
      pattern: RegExp(r'OutOfMemoryError|Java heap space|Metaspace|Gradle build daemon disappeared', caseSensitive: false),
      headline: 'Gradle ran out of memory',
      suggestion: 'Increase `org.gradle.jvmargs` in android/gradle.properties (for example `-Xmx4G`).',
    ),
    _Rule(
      pattern: RegExp(r'fvm.*(not found|No such file)|fvm: command not found', caseSensitive: false),
      headline: 'FVM is not available',
      suggestion: 'Install FVM with `brew install fvm` or `dart pub global activate fvm`, then reopen Flautima.',
    ),
    _Rule(
      pattern: RegExp(r'Sdk manager|Failed to find target with hash string|ANDROID_HOME', caseSensitive: false),
      headline: 'Android SDK is missing or misconfigured',
      suggestion: 'Install the Android SDK via Android Studio and set ANDROID_HOME (Flautima checks ~/Library/Android/sdk too).',
    ),
    _Rule(
      pattern: RegExp(r'No such file or directory.*pubspec\.yaml|Could not find a file named "pubspec\.yaml"', caseSensitive: false),
      headline: 'Project directory is invalid',
      suggestion: 'Select a folder that contains pubspec.yaml, then refresh the dashboard.',
    ),
    _Rule(
      pattern: RegExp(r'Could not resolve all (files|dependencies)|Failed to download|SocketException|Could not resolve host', caseSensitive: false),
      headline: 'Dependency download failed',
      suggestion: 'Check your network connection and run `fvm flutter pub get` in the project, then retry.',
    ),
    _Rule(
      pattern: RegExp(r'Unable to (find|locate) an? (Android|iOS) (Sdk|SDK)|No Android SDK found|No iOS SDK|Xcode.*not installed', caseSensitive: false),
      headline: 'Platform SDK not installed',
      suggestion: 'Run `flutter doctor` to see which SDK (Android or Xcode) is missing.',
    ),
    _Rule(
      pattern: RegExp(r'version solving failed|Because .* depends on', caseSensitive: false),
      headline: 'Dependency resolution failed',
      suggestion: 'Run `fvm flutter pub get` in the project and fix the reported dependency conflict.',
    ),
  ];

  /// Returns the best matching error card for [output], or null.
  static RunError? analyze(String output) {
    if (output.trim().isEmpty) return null;
    for (final rule in _rules) {
      final match = rule.pattern.firstMatch(output);
      if (match != null) {
        final lines = output.split('\n');
        String? evidence;
        for (final line in lines) {
          if (rule.pattern.hasMatch(line)) {
            evidence = line.trim();
            break;
          }
        }
        return RunError(headline: rule.headline, suggestion: rule.suggestion, evidence: evidence);
      }
    }
    return null;
  }
}

class _Rule {
  final RegExp pattern;
  final String headline;
  final String suggestion;

  const _Rule({required this.pattern, required this.headline, required this.suggestion});
}
