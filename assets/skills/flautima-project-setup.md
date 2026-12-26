---
name: flautima-project-setup
description: Prepare a Flutter mobile project so Flautima (a macOS release tool) can detect its environments, build it, and upload it to Google Play, TestFlight and Firebase App Distribution. Use when asked to set up, refactor or check a Flutter project for Flautima.
---

# Prepare this Flutter project for Flautima

You are working inside a Flutter mobile project. Make it meet the requirements
below, then give the user the handover in step 5.

Flautima is a macOS app that reads the project and runs `flutter` (or
`fvm flutter`), `git` and `fastlane` on it. It reads identifiers and environment
settings from the project files, so those files must be written in the forms
described here.

## Ground rules

- Inspect first, then show the user a plan, and wait for approval before editing.
- Work on a new branch. If there are uncommitted changes, ask how to handle them.
  Do not commit or push unless the user asks.
- Never change the `applicationId` or bundle identifier that the production app is
  already published under. Changing it creates a different app in the stores.
- Never create or replace a signing keystore, certificate or provisioning profile
  for a published app. Ask the user for the existing one.
- Never print, commit or move secrets: keystores, passwords, service account JSON,
  `.p8` keys. Do not ask the user to paste them into the chat.
- Keep what the app does today. In particular, a build that currently gets the
  production configuration by default must not silently change.
- Do not upload anything to a store. Building locally is enough to verify.
- If something is already compliant, leave it alone.

## 1. Inspect and report

Check each item and report it as **ok**, **to change** or **needs the user**.

| Area | What to look at |
| --- | --- |
| Layout | `pubspec.yaml` and `lib/` in the folder the user will open in Flautima |
| Flutter version | `.fvmrc`, `.fvm/`, `environment:` in `pubspec.yaml`, `flutter --version` |
| Git | repository, `origin` remote, `git ls-remote --heads origin` works without a prompt |
| Version | `version:` in `pubspec.yaml`; whether Gradle or Xcode hardcodes it |
| Android IDs | `applicationId`, `productFlavors`, suffixes in `android/app/*.gradle(.kts)` |
| iOS IDs | Runner build configurations, schemes, `PRODUCT_BUNDLE_IDENTIFIER`, `Info.plist` |
| Environments | how the app picks development / staging / production today |
| Signing | Android release signing config; Xcode team, certificate, profiles, `ExportOptions.plist` |
| Tooling | `Gemfile`, fastlane folders, CI workflows, build scripts, `.vscode/launch.json` |
| Services | Firebase, deep links, OAuth, push: anything registered against an app ID |

## 2. Ask the user

Ask only what the inspection did not answer.

1. **Flavors or a single app ID?**
   - *Single ID* (smaller change): no flavors. Environments differ only in their
     dart defines.
   - *Flavors*: `development`, `staging` and `production` install side by side
     with their own IDs. This needs changes on both platforms, new app IDs for the
     non-production flavors, and matching Firebase/OAuth/push registrations.
2. Which app IDs are already published, and on which store?
3. Which backend and settings does each environment use?

## 3. Make the changes

### 3.1 Project basics

- `pubspec.yaml` and `lib/` sit at the root of the folder opened in Flautima.
- `version: <name>+<build>`, for example `version: 1.4.0+27`. Flautima can edit
  it, but never bumps it on its own, and both stores reject a repeated build number.
- If Dart code needs the version as constants, keep them in `app_config.dart`
  under `lib/`, as `static const String latestAppVersion = '1.4.0';` and
  `static const String latestAppBuild = '27';` (or `appVersion` / `appBuild`).
  Flautima updates these together with `pubspec.yaml`.
- Android uses `flutter.versionCode` and `flutter.versionName`. iOS uses
  `$(FLUTTER_BUILD_NUMBER)` and `$(FLUTTER_BUILD_NAME)`. No hardcoded numbers.
- Keep the default build output directories under `build/`.

### 3.2 Flutter version (recommended)

Pin the version the project already uses; do not upgrade it as part of this task.

```bash
fvm install <version>
fvm use <version>
```

Commit `.fvmrc` and add `.fvm/` to `.gitignore`.

### 3.3 Git

The folder is a git repository with a reachable `origin` remote, authenticated by
an SSH key or credential helper. If there is no remote, ask the user for its URL.

### 3.4 Environment configuration

Use one dart define file per environment:

```text
config/development.json
config/staging.json
config/production.json
```

```json
{
  "APP_ENV": "staging",
  "API_BASE_URL": "https://staging.example.com"
}
```

Rules:

- A flat JSON object: no nested objects or arrays.
- At least one key the Dart code reads with `String.fromEnvironment`,
  `bool.fromEnvironment` or `int.fromEnvironment`.
- No secrets. Every value is compiled into the app and can be extracted.
- Commit the files if their values may live in the repository. Otherwise commit
  `*.example.json` copies and tell the user which real files to create.

Read the values in one place. Use a `switch` **statement** with string `case`
labels, in a file that also names the key, so Flautima can tell which values are
supported:

```dart
const appEnv = String.fromEnvironment('APP_ENV', defaultValue: 'production');

void configureEnvironment() {
  switch (appEnv) {
    case 'development':
      // development settings
      break;
    case 'staging':
      // staging settings
      break;
    case 'production':
      // production settings
      break;
    default:
      throw ArgumentError.value(appEnv, 'APP_ENV', 'Unsupported environment');
  }
}
```

Keep the project's existing `defaultValue` and any extra values it already
supports. Separate entry points are optional: if the project uses them, name them
`lib/main_development.dart`, `lib/main_staging.dart` and
`lib/main_production.dart`. Without them Flautima builds `lib/main.dart`.

### 3.5 Flavors (only if the user chose them)

Name them `development`, `staging` and `production`. Each one must exist on every
platform the app ships to.

**Android**, in `android/app/build.gradle.kts` (adapt for Groovy):

```kotlin
android {
    defaultConfig {
        applicationId = "com.company.app" // the published ID
    }
    flavorDimensions += "environment"
    productFlavors {
        create("development") {
            dimension = "environment"
            applicationIdSuffix = ".dev"
        }
        create("staging") {
            dimension = "environment"
            applicationIdSuffix = ".staging"
        }
        create("production") {
            dimension = "environment"
        }
    }
}
```

`applicationId` and `applicationIdSuffix` must be literal strings. Do not build
them from variables or properties, or generate flavors in a loop: Flautima reads
the file as text and will show "Not detected".

**iOS**:

- For each flavor, add the build configurations `Debug-<flavor>`,
  `Release-<flavor>` and `Profile-<flavor>` to the project and the Runner target.
- Add a **shared** scheme named exactly `<flavor>` that uses them.
- Set `PRODUCT_BUNDLE_IDENTIFIER` in each configuration, as a literal or through a
  variable defined in that configuration's `.xcconfig`.
- Map the new configurations in the `Podfile` and run `pod install`.
- Prefer a script using the `xcodeproj` Ruby gem (installed with CocoaPods) over
  editing `project.pbxproj` by hand.

**Then** register the new IDs with the services found in step 1 (for Firebase, a
client per flavor in `google-services.json` and the matching
`GoogleService-Info.plist`), and update CI workflows, build scripts and
`.vscode/launch.json` to pass `--flavor`. Once flavors exist, a build without
`--flavor` fails.

### 3.6 Signing

Builds run unattended: no prompts, and no variables exported from a shell profile
(Flautima passes on `PATH`, not your other exports). Flautima does not hand a
keystore password to Gradle, so the project must load it itself.

**Android**: read `android/key.properties`, which is gitignored and stays on the
user's Mac:

```kotlin
import java.util.Properties

val keystoreProperties = Properties()
val keystoreFile = rootProject.file("key.properties")
if (keystoreFile.exists()) {
    keystoreFile.inputStream().use { keystoreProperties.load(it) }
}

android {
    signingConfigs {
        create("release") {
            if (keystoreFile.exists()) {
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
            }
        }
    }
    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
        }
    }
}
```

`storeFile` is absolute or relative to `android/app`. A release build must never
fall back to the debug key, because Google Play rejects it.

**iOS**: a team is set on the Runner target, an Apple Distribution certificate is
in the Mac's keychain, and signing works with
`flutter build ipa --release --export-method=app-store`. Flautima does **not**
pass `--export-options-plist`, so the build must not depend on one.

### 3.7 Upload tooling

- fastlane is needed for Google Play uploads (`brew install fastlane`).
- If there is a `Gemfile` in the project root, Flautima runs `bundle exec
  fastlane`, so it must include `gem "fastlane"` and `bundle install` must succeed.
- Flautima passes its own store credentials and uploads only the binary (no
  metadata or screenshots). No `Fastfile` changes are required.

### 3.8 Firebase App Distribution (only if the user sends test builds through it)

Flautima builds, then runs the Firebase CLI. No Fastlane plugin or project script
is needed; leave existing ones in place.

- Each Android package has a client in a `google-services.json` under
  `android/app/`, and each iOS bundle ID has a `GoogleService-Info.plist` under
  `ios/` with matching `BUNDLE_ID`. `flutterfire configure` creates both. With
  flavors, put each file in a folder named after its flavor, such as
  `android/app/src/staging/`. Flautima reads the Firebase app ID from these files.
- The Firebase CLI is installed (`brew install firebase-cli`) and the user has run
  `firebase login`, or has a service account key with the Firebase App
  Distribution Admin role to add in Flautima.
- iOS test builds are signed ad hoc (or development or enterprise), so tester
  devices must be registered with the Apple team.
- Optional: `FIREBASE_DISTRIBUTION_GROUPS` and `FIREBASE_DISTRIBUTION_TESTERS`
  (comma-separated) in the project's `.env` are suggested as recipients the first
  time. Keep `.env` gitignored.

Do not run a distribution while verifying: it sends the build to real testers.

## 4. Verify

Run the commands Flautima runs, once per environment. Leave out `--flavor` if
there are no flavors, and `--target` if there is no per-environment entry point.
Use `flutter` instead of `fvm flutter` if the version is not pinned.

```bash
fvm flutter build apk --release --flavor=staging --target=lib/main_staging.dart --dart-define-from-file=config/staging.json
fvm flutter build appbundle --release --flavor=staging --dart-define-from-file=config/staging.json
fvm flutter build ipa --release --export-method=app-store --flavor=staging --dart-define-from-file=config/staging.json
```

Also run `flutter analyze` and the existing tests. Report every command that
failed or that you could not run, with the reason. Do not describe an unverified
build as working.

## 5. Handover

Finish with this, filled in:

| Environment | Flavor | Target | Dart define file | Android package | iOS bundle ID |
| --- | --- | --- | --- | --- | --- |
| Development | | | | | |
| Staging | | | | | |
| Production | | | | | |

Then list what the user still has to do:

- Open the project in Flautima and check that the values above match what it shows.
  Package and bundle IDs are detected and read-only. Clear any other field that
  holds an old value and save, so it is detected again.
- Add under Flautima → Settings → Credentials: the Google Play service account
  JSON, and the App Store Connect API key (Key ID, Issuer ID, `.p8` file). A
  Firebase service account is optional if they use `firebase login`.
- In Google Play Console: the app exists, its first bundle was uploaded by hand,
  and the service account may release it.
- In App Store Connect: an app record exists for each bundle ID to be uploaded.
- In the Firebase console, if used: App Distribution is opened once for each app
  and the tester groups exist.
- Any file you could not create (keystore, `key.properties`, define files) and any
  service registration that is still missing.
