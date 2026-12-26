# Flautima

A macOS desktop app (Flutter Desktop, bundle id `com.flautima.app`) that wraps the day-to-day release workflow of a Flutter mobile project: onboarding, project inspection (pubspec / FVM / Git graph / environments), APK builds, Google Play, TestFlight and Firebase App Distribution uploads, and launchd-backed scheduled APK builds that run even when the app is quit.

The app has **zero third-party Dart dependencies** — everything (state storage,
Keychain access, process streaming, notifications, launchd plists) is implemented
on top of `dart:io` plus a small Swift method channel in the runner.

## Requirements

- macOS 12.0 or newer (the Xcode project's deployment target).
- Flutter 3.38+ with macOS desktop enabled (`flutter config --enable-macos-desktop`).
  `.fvmrc` pins 3.38.5: on a Mac with an older Flutter, run `fvm install` and then
  `fvm flutter run -d macos`, which leaves the global SDK as it is.
- For Android builds/uploads: the Android SDK, a keystore, and (optionally)
  [`fastlane`](https://fastlane.tools) for `supply`.
- For iOS/TestFlight uploads: Xcode with code signing, plus `fastlane` (`pilot`) or
  the bundled `xcrun altool` fallback.
- For Firebase App Distribution: the Firebase CLI (`brew install firebase-cli`).
- [FVM](https://fvm.app) is only needed when a project pins a Flutter version
  (`.fvmrc`, `.fvm/fvm_config.json` or `fvm_config.json`). When FVM is installed
  **and** the project pins a version, every build runs through `fvm flutter …`.

## Running

```bash
flutter pub get
flutter run -d macos          # development
flutter build macos --debug   # build/macos/Build/Products/Debug/Flautima.app
flutter build macos --release # build/macos/Build/Products/Release/Flautima.app
```

The app is **not sandboxed** (see `macos/Runner/*.entitlements`) because it must be
able to spawn `flutter`, `fvm`, `fastlane`, `git` and `launchctl`, and read projects
outside its container. It keeps `com.apple.security.cs.allow-jit` for debug builds.

Release and profile builds are **single-architecture** (the host arch: arm64 on
Apple Silicon, x86_64 on Intel) because `macos/Runner/Configs/Release.xcconfig`
pins `ARCHS = $(NATIVE_ARCH)` — see the troubleshooting note about Xcode 27's
`lipo -verify_arch` below. Debug builds and `flutter run -d macos` are unaffected.

## Testing

```bash
flutter analyze
flutter test
```

Test suites under `test/` cover the pubspec parser, git-graph parsing (including a
real temporary repository), command argument vectors, launchd plist generation
(`plutil -lint`), the state store (round-trip + corrupt-file recovery), the project
lock, log masking/rotation, credential validation with an in-memory keychain,
`ScheduledJob` schedule math, the headless `JobRunner`, and a first-launch
onboarding widget test. Tests redirect `AppPaths.homeOverride` to temp folders and
never touch your real Application Support, Logs or LaunchAgents directories.

## First launch / onboarding

1. **Welcome** – what Flautima does, plus a download of
   [`flautima-project-setup.md`](docs/skills/flautima-project-setup.md): a skill
   to give an AI agent in your own project so it is refactored to fit Flautima.
2. **Project** – pick or paste a Flutter project folder (validated as
   `pubspec.yaml` + `lib/`); if you point at a parent folder it offers the
   sub-folders that look like projects.
3. **Check** – preflight checks (Flutter, git remote, Android and Xcode tools,
   credentials) before the first build. Two optional panels help fix things:
   - *Flutter version (FVM)*: `brew install fvm`, `fvm install <version>` and
     `fvm use <version>` in one click;
   - *Git repository*: status, remote and credential hints, plus `git init` /
     `git remote add origin …`.

Progress is persisted in `state.json` (`onboardingStep`), so quitting mid-wizard
resumes exactly where you left off. Adding another project later reuses the same
wizard with a Cancel button.

## Keyboard shortcuts

| Keys | Action |
| --- | --- |
| ⌘1 – ⌘5 | Dashboard, Scheduler, Build History, Analyze, Settings |
| ⌘, | Settings |
| ⌘↩ | Start the build chosen on the dashboard |
| ⌘R | Refresh the project |
| ⌘L | Show or hide the log |

## Analyze

The **Analyze** page reads the active project; it changes nothing in it. Apart
from the update check, nothing leaves the Mac, and no Android SDK, Java or Xcode
is needed.

- **Structure** – the folders and Dart files with line counts, what each file
  imports and what imports it, circular imports (groups of files that reach each
  other) and `lib/` files that nothing imports. Entry points, environment targets,
  generated files and local packages' public libraries are never called unused.
  Treat the list as a lead: code generators can use a file without importing it.
- **Packages** – direct, dev and transitive dependencies from `pubspec.yaml`,
  `pubspec.lock` and `.dart_tool/`: locked version, source, plugin platforms,
  what pulls each one in and which files import it. It flags packages imported
  but not declared, declared ones with no import, and dev dependencies used in
  `lib/`. **Check for updates** runs `flutter pub outdated`, which sends the
  project's package names to pub.dev, and adds newer versions, discontinued and
  retracted releases and security advisories.
- **App builds** – the APKs, app bundles and IPAs under `build/` and in Build
  History:
  - size by category, the largest files and an estimated download per CPU type
    (an estimate: Play and App Thinning split builds further);
  - permissions, security settings and exported components, or iOS purpose texts
    and App Transport Security;
  - the signing certificate and provisioning profile. They are read, not
    verified;
  - store readiness: target API level, 64-bit code, 16 KB page size, release
    signing and expiry dates.

The store rules and their sources are in
`lib/services/analysis/store_rules.dart`. Stores change them, so check the file
when a result looks out of date.

## Where Flautima keeps things

| What | Location |
| --- | --- |
| State | `~/Library/Application Support/Flautima/state.json` (atomic tmp + rename; unreadable state is backed up to `state.json.corrupt` and replaced with defaults) |
| Locks | `~/Library/Application Support/Flautima/locks/` (`<projectId>`, `state`, `build-slot-<n>` and `ws-<projectId>-<n>`) |
| Temporary project copies | `~/Library/Caches/com.flautima.app/workspaces/` |
| Build logs | `~/Library/Logs/Flautima/builds/<runId>.log` |
| Job logs | `~/Library/Logs/Flautima/jobs/<jobId>/<YYYYMMDD-HHMMSS>.log` (newest 30 kept) + `launchd.out.log` captured by launchd |
| LaunchAgents | `~/Library/LaunchAgents/com.flautima.job.<jobId>.plist` |

State mutations are serialised with a `state` lock; a per-project lock ensures only
one build at a time uses a project's `build/` (others use a copy, see
[Parallel builds](#parallel-builds)). Locks
record their pid and are considered stale (and reclaimed) when that pid is gone or
the lock file is unreadable.

## Credentials (Keychain layout)

Secrets live **only** in the macOS Keychain (native `Security.framework` bridge in
`MainFlutterWindow.swift`, with a `/usr/bin/security` CLI fallback). Nothing secret
is ever written to `state.json`, log files or launchd plists.

| Secret | Keychain service | Account |
| --- | --- | --- |
| Google Play service account JSON | `com.flautima.play.<projectId>` | `service-account-json` |
| App Store Connect API key (Key ID, Issuer ID, `.p8`) | `com.flautima.asc.<projectId>` | `api-key` |
| Firebase service account JSON (optional) | `com.flautima.firebase.<projectId>` | `service-account-json` |
| Android keystore password | `env.keychainCredentialRef` (default `com.flautima.signing.<envId>`) | `keystore-password` |

During an upload the secret is materialised into a `0700` temp directory with
`0600` files (e.g. `play-service-account.json` for `fastlane supply --json_key`,
or `AuthKey_<id>.p8` / an API-key JSON for `pilot`) and deleted when the run ends.
Logs are filtered through `LogService.maskSecrets`, which replaces known secret
values and `password=`, `token:`, `api_key=`-style patterns with `••••••`.

## Builds and uploads

- **Build APK** – `flutter build apk` (or `fvm flutter build apk`) with the selected
  environment's `--flavor`, `--target`, `--dart-define-from-file`, per-build
  `--dart-define` overrides, `--split-per-abi` and `--obfuscate
  --split-debug-info=<path>`. The `--debug/--profile/--release` flag follows the
  selected build mode.
- **Upload to Play** – one signed `.aab` is built once (`flutter build appbundle
  --release`) and reused for every selected track: one `fastlane supply` invocation
  per track (`--aab`, `--track`, `--package_name`, `--json_key`,
  `--skip_upload_metadata/images/screenshots`). `PlayTrack.all` fans out to
  internal → beta → production. If the project has a `Gemfile`, commands run via
  `bundle exec`. Production uploads always ask for confirmation first, and blocking
  preflight problems (missing package name, missing credentials, …) are shown
  before the run starts.
- **TestFlight** – `flutter build ipa --release --export-method=app-store`, then
  `fastlane pilot upload --api_key_path …` when fastlane is available, otherwise
  `xcrun altool --upload-app` with the `.p8` placed under
  `./private_keys/AuthKey_<id>.p8` in a temp working directory. Before archiving,
  `AscVerifier` signs an ES256 token with the stored `.p8` and asks
  `GET /v1/apps` whether Apple accepts the key: a 401 (revoked key, wrong Issuer
  ID, wrong `.p8`) or 403 (role too narrow) stops the run immediately instead of
  after a five-minute archive. Network errors never block the build.
- **Firebase App Distribution** – builds a release APK or AAB, or an ad hoc,
  development or enterprise IPA, then runs `firebase appdistribution:distribute`.
  A dialog shows the app ID, groups, tester emails and release notes before
  anything is sent. The app ID is read from `google-services.json` /
  `GoogleService-Info.plist`; groups and testers are remembered per environment,
  and first suggested from `FIREBASE_DISTRIBUTION_GROUPS` / `_TESTERS` in `.env`.
  It signs in with the stored service account, or with `firebase login` when none
  is stored. With a key, the CLI gets an empty config folder for that run, because
  a signed-in account would otherwise take priority over the key.
- The **app version** is editable: click the version chip on the dashboard. It
  writes `version:` in `pubspec.yaml` and the version constants in
  `lib/**/app_config.dart` (`appVersion`, `latestAppVersion`, `latestAppBuild`, …),
  listing each change before saving. This is the only time Flautima writes to a
  project, and it never bumps the version on its own.
- The open project is **watched**: edits to `pubspec.yaml`, Gradle, Xcode, dart
  define and `lib/` files, and branch or commit changes, update the app within a
  second.
- Every run streams into the in-app log drawer, is written to a log file, and is
  recorded in **Build History** with status, exit code, duration, artifacts and a
  replayable log (`meta.error` / `meta.suggestion` hold the mapped failure hint).
- Runs can be cancelled: the child process gets `SIGTERM`, then `SIGKILL` after 5s,
  and its children are cleaned up via `pkill -P`.
- While anything builds, one shared `caffeinate -i -s -w <pid>` stops idle sleep.
  It ends with Flautima, even after a crash.
- Gradle daemons started by Flautima exit after 15 idle minutes, unless your
  `gradle.properties` sets `org.gradle.daemon.idletimeout`.

## Parallel builds

Several builds can run at once: different build types or environments of one
project, or different projects. Each has its own tab in the log drawer.

- **Limit** – 2 at a time by default, 1–4 under Settings → General. Further builds
  queue and start in order. The limit also covers scheduled jobs.
- **On battery** – one build at a time unless you turn that off. Running builds are
  never stopped.
- **Same project** – the first build uses the project folder. Any other build of
  that project runs in a temporary copy under
  `~/Library/Caches/com.flautima.app/workspaces/`, cloned with `cp -c` so it is
  quick and includes uncommitted and git-ignored files. Build output folders and
  tool caches are not copied, so **a copied build starts cold and is slower**.
- **Output of a copied build** – APK, AAB, IPA, R8 mapping, debug symbols and the
  `.xcarchive` are moved to `<project>/build/flautima/<runId>/` before the copy is
  deleted. They pile up there until you delete them or run `flutter clean`.
- **Projects that are not copied** – pub workspace members, and projects with path
  dependencies two or more folders up. Their builds wait for the project folder.

Two builds uploading the same app with the same build number can still be rejected
by the store. Queued builds are dropped if Flautima quits.

## Scheduled jobs (launchd)

The **Scheduler** page creates jobs bound to a project + environment: daily at
`HH:MM`, weekly on a chosen weekday, or a one-off date/time, with their own APK
build options. Enabling a job writes
`~/Library/LaunchAgents/com.flautima.job.<jobId>.plist` (linted with `plutil -lint`)
and bootstraps it into `gui/<uid>`; disabling or deleting the job boots it out and
removes the file.

The plist contains **no secrets**: it passes only `--flautima-job <jobId>` plus
`FLAUTIMA_JOB_ID`, `HOME` and the resolved `PATH` as environment variables.
`StartCalendarInterval` maps the schedule to `Weekday`/`Month`/`Day`/`Hour`/`Minute`.
When the agent fires, the app binary starts in headless mode
(`HeadlessRunner.detectJobId` → `HeadlessRunner.runJob`): the Swift runner hides the
window and the dock icon (`NSApp.setActivationPolicy(.prohibited)`), `JobRunner.run`
executes the build with the same pipeline as the dashboard, writes the run log,
updates `state.json` (`lastRunAt`, `lastStatus`, `lastExitCode`, `lastDurationMs`,
`lastLogPath`) and the history entry, posts a macOS notification via `osascript`,
and exits with the job's exit code. A successful one-off job disables itself.

Nothing is ever fired twice by Flautima itself — launchd owns the schedule. The
dashboard's **Run now** button calls the same `JobRunner.run` in-process.

Manual smoke test of the headless path:

```bash
FLAUTIMA_JOB_ID=<jobId> build/macos/Build/Products/Release/Flautima.app/Contents/MacOS/Flautima
# or: launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.flautima.job.<jobId>.plist
#     launchctl bootout  gui/$(id -u)/com.flautima.job.<jobId>
```

## Settings

- **Environments** – per project: label, `--flavor`, `--target`,
  `--dart-define-from-file`, default Play track, and the Keychain reference used
  for the keystore password. Development, Staging and Production are created by
  default.
  - The **Android package name** and **iOS bundle id** are read-only. They are
    detected per flavor from the Gradle files under `android/app` and the Runner
    target's `Release` / `Release-<flavor>` build configurations, and re-read on
    every refresh. A value built from variables shows as *Not detected*.
  - **Flavor** and **target** are filled in while empty or still the default:
    the matching flavor (`development`/`dev`, …) or `lib/main_<env>.dart`, and
    left empty when the project has none.
  - **Dart defines** typed here are stored by Flautima. An environment selector
    such as `APP_ENV` is filled in when the code has a matching `case` label.
  - The **dart define file** is searched for when the field is empty or still holds
    a missing default: environment-named files (`config/staging.json`,
    `.env.staging`, …) or shared ones (`.env`, `dart_define.json`) holding keys the
    app reads with `fromEnvironment`. A path you typed yourself is never replaced.
  - The **FVM pin** is re-read from `.fvmrc` at the same time.
- **Credentials** – Google Play service account JSON and App Store Connect API key
  (Key ID, Issuer ID, `.p8` file picker) per project; keystore passwords per
  environment. Each card shows whether a secret is stored and allows replacing or
  deleting it. The App Store Connect card also has **Verify with Apple**, which
  checks the typed values (or the stored key when the fields are empty) against
  the App Store Connect API and explains a rejection.
- **General** – the IDE command used by *Open in IDE* (for example
  `code`, `idea`, `open -a "Android Studio"`), git graph depth
  (`SettingKeys.gitGraphLimit`), parallel builds, one build at a time on battery,
  and keep-awake during builds.
- **Uninstall** – the danger zone that removes Flautima and all its data from the
  Mac; see [Uninstall (in-app)](#uninstall-in-app).

Logs are never shown unmasked: the UI consumes the same masked stream that is
written to disk. The log drawer follows a live run until you scroll up, replays a
finished one, or opens the underlying log file in the default editor. Drag its top
edge to resize it; double-click the edge to reset.

## Uninstall (in-app)

**Settings → Uninstall → "Uninstall Flautima…"** removes the app and everything it
stored on this Mac. The button opens a confirmation dialog that lists exactly what
will be deleted, then shows each step live and a final summary:

| Step | What it does |
| --- | --- |
| Scheduled jobs & LaunchAgents | Boots out and deletes every `~/Library/LaunchAgents/com.flautima.job.*.plist` — both the jobs in `state.json` and any orphan plists |
| Keychain credentials | Deletes the records Flautima knows about: `com.flautima.play.<projectId>`, `com.flautima.asc.<projectId>`, `com.flautima.firebase.<projectId>` and the keystore password for every environment (`env.keychainCredentialRef`, default `com.flautima.signing.<envId>`) |
| State & locks | Removes `~/Library/Application Support/Flautima` (state.json, `.corrupt` backup, locks) |
| Logs | Removes `~/Library/Logs/Flautima` (job and build logs) |
| Caches & preferences | Removes `~/Library/Caches/com.flautima.app`, `~/Library/Preferences/com.flautima.app.plist`, `HTTPStorages`, `WebKit` and `Saved Application State` for the bundle id |
| App bundle | Optional checkbox: moves the running `Flautima.app` to the Trash via `NSWorkspace.recycle` (osascript fallback) |

The dialog refuses to run while a build or upload is in flight, each step is
isolated (a failure — e.g. a locked Keychain — is reported without stopping the
others), and afterwards the in-memory state is reset so the app behaves like a
fresh install (onboarding starts over) and nothing is written back to disk until
you start using it again. **Uninstalling never modifies your Flutter projects.**

Notes:
- Keychain services are only deleted when they are referenced by the current
  state; records from projects that were already removed from `state.json` cannot
  be enumerated without prompting for Keychain access, so remove those with
  `security delete-generic-password -s com.flautima.play.<projectId>` if needed.
- Moving the running app to the Trash works (macOS keeps the process alive); quit
  Flautima afterwards to finish.

## Project layout

```
lib/
  app.dart                 FlautimaApp / AppScope wiring
  main.dart                GUI entry + headless (--flautima-job) branch
  core/
    analysis_controller.dart  state of the Analyze page
    app_controller.dart    ChangeNotifier: state, onboarding, projects, scheduled jobs
    run_controller.dart    build runs and the log drawer
    app_paths.dart         single source of truth for filesystem locations
    headless_runner.dart   launchd entry point
    log_buffer.dart        one run's output, redrawn without rebuilding the app
  models/                  AppState, ProjectConfig, EnvironmentProfile,
                           BuildOptions, BuildRecord, ScheduledJob, Preflight
    analysis/              what the analyzers report
  services/
    analysis/              code, package and APK/AAB/IPA analyzers, store rules
    build_scheduler.dart   parallel build limit and queue
    build_service.dart     APK / AAB+Play / IPA+TestFlight / Firebase pipelines
    build_workspace.dart   temporary project copies for parallel builds
    command_builder.dart   command argument vectors + artifact discovery
    credential_service.dart  Keychain-backed credentials + validation
    error_mapper.dart      maps tool output to friendly failure hints
    firebase_config.dart   Firebase app ids from the project's config files
    git_service.dart       status + `git log --graph` parsing
    job_runner.dart        shared by launchd and "Run now"
    keep_awake.dart        shared caffeinate assertion
    keychain_service.dart  Security.framework channel + CLI fallback
    launchd_service.dart   plist generation, bootstrap/bootout
    log_service.dart       masked log files + rotation
    notification_service.dart  osascript notifications
    preflight_service.dart environment checks / blockers
    process_runner.dart    PATH-resolved spawning, streaming, SIGTERM→SIGKILL
    project_inspector.dart pubspec + FVM + git inspection
    project_lock.dart      per-project and state locks (pid-liveness)
    shell_env.dart         login-shell PATH probing
    state_store.dart       atomic JSON state file
    uninstall_service.dart full uninstall: LaunchAgents, Keychain, state,
                           logs, caches/prefs, optional app-bundle trash
  ui/                      theme, shell, log drawer, dashboard, onboarding,
                           scheduler, history, analyze, settings widgets
    settings/uninstall_card.dart    Settings danger-zone card
    settings/uninstall_dialog.dart  confirm → per-step progress → result
macos/Runner/MainFlutterWindow.swift   native channel: directory/file pickers,
                                       reveal/open, launch args, Keychain
```

## Troubleshooting

- **`flutter`/`fvm` not found when launched from Finder** – GUI apps do not inherit
  `.zshrc`. Flautima probes your login shell (`zsh -ilc 'printf %s "$PATH"'`) once
  and merges Homebrew, `~/.pub-cache/bin`, `~/fvm/bin`, `~/.fvm/bin` and friends.
- **A job reports "Project is busy"** – it waited 25 minutes for a free slot or
  folder. Locks in `~/Library/Application Support/Flautima/locks/` are reclaimed
  automatically once their pid is gone.
- **Xcode reports `MACOSX_DEPLOYMENT_TARGET`** – the project targets macOS 12.0; make
  sure `macos/Runner.xcodeproj/project.pbxproj` was not reverted to 10.15.
- **Release/Profile builds are single-architecture (host arch)** – `macos/Runner/Configs/Release.xcconfig`
  sets `ARCHS = $(NATIVE_ARCH)` because Flutter's macOS release/profile build
  verifies the engine framework with `lipo -verify_arch <archs>` while Xcode 27's
  `lipo` rejects multi-arch invocations (`-verify_arch requires exactly one input
  file`). Debug is unaffected (it builds with a concrete
  `platform=macOS,arch=<host>` destination and `ONLY_ACTIVE_ARCH=YES`). The result
  is an arm64 app on Apple Silicon / x86_64 on Intel; if you hit
  `release_unpack_macos failed … does not contain architectures "arm64 x86_64"`
  your `Release.xcconfig` override was lost. Once your Flutter SDK/Xcode combo
  supports universal builds again, override it on the command line:
  `FLUTTER_XCODE_ARCHS="arm64 x86_64" flutter build macos --release`.
- **Stale "running" history entries** – those come from runs that were killed hard
  (e.g. `kill -9` or a crash); start a new run or ignore them.

