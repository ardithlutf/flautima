# PRD: Flautima — Native Desktop App for Flutter Developer Automation

| Field | Value |
| :--- | :--- |
| **Product Name** | Flautima |
| **Document Status** | Draft — Development Spec |
| **Version** | 1.0 |
| **Primary Platform** | macOS (Apple Silicon & Intel) — `[Min macOS Version, e.g., 13.0+]` |
| **Target Users** | Mobile Flutter Engineers & Release Managers |
| **Tech Stack** | `[TBD — e.g., Swift/SwiftUI, Flutter Desktop, or Tauri]` |

## 1. Product Summary & Goals

**Flautima** is a lightweight native desktop utility that eliminates repetitive local CLI workflows for Flutter developers. It unifies project bootstrapping (FVM + Git), multi-environment build configuration, one-click Android/iOS store deployments, and unattended background APK builds.

### Core Goals

* Reduce manual setup and release errors across `development`, `staging`, and `production` flavors.
* Provide a single-glance dashboard for project health, version state, and Git commit history.
* Execute reliable, signed builds and store uploads without requiring developers to memorize `flutter`, `fvm`, or `fastlane` flags.
* Support scheduled APK builds that execute independently of the GUI window state.

### Non-Goals (v1)

* Cloud CI/CD runner hosting (all builds execute locally on the host machine).
* Remote team collaboration, PR code review, or Git merge conflict resolution UI.
* Windows/Linux packaging and native signing workflows (macOS-first for iOS/TestFlight support).
* Automated store metadata/screenshot management.

## 2. System Architecture & Constraints

| Layer | Responsibility | Key Technical Notes |
| :--- | :--- | :--- |
| **Native UI Layer** | Onboarding wizard, Dashboard, real-time log drawer, scheduler UI | Never block the main UI thread; stream subprocess stdout/stderr asynchronously. |
| **CLI Orchestrator** | Execute `fvm`, `flutter`, `git`, `fastlane`, `bundle exec`, and `xcodebuild` | Resolve user shell `PATH` explicitly (GUI apps on macOS do not inherit `.zshrc`/`.bash_profile`). |
| **Background Daemon** | Unattended scheduled APK builds when app window is closed | Register via macOS `launchd` (`~/Library/LaunchAgents/com.flautima.job.*.plist`) for user-session persistence; see constraint below regarding sleep/lid-closed state. |
| **Credential Store** | Google Play service account JSON, App Store Connect API keys, keystore passwords | Store exclusively in **macOS Keychain**; never persist plaintext secrets in config JSON or logs. |
| **Local State Store** | Registered projects, environment configs, job definitions, build history metadata | Store in `~/Library/Application Support/Flautima/` (SQLite or versioned JSON). |

> **Critical macOS Constraint (Background Jobs):** When the user closes the Flautima window or quits the app, a `launchd` agent will still fire on schedule. However, if the Mac enters sleep mode or the lid is closed on battery, macOS suspends CPU execution. v1 must either: (a) run missed jobs immediately on next wake (`launchd` default behavior for `StartCalendarInterval`), and (b) optionally offer a `caffeinate`-backed wake/keep-awake hint while a job is actively building.

## 3. Functional Requirements

Priority notation: **P0** = Must-have for MVP, **P1** = High-value fast-follow.

### Module A: Onboarding & Project Setup

| ID | Requirement | Details & Edge Cases | Priority |
| :--- | :--- | :--- | :--- |
| **ONB-1** | **App Tutorial & Intro** | Brief 2–3 screen walkthrough highlighting Flautima's core automation flows (Setup → Env → Quick Actions → Scheduler). Include a **Skip** button and do not block returning users. | P0 |
| **ONB-2** | **Persistent Progress Bar** | Visual step indicator spanning all onboarding steps (`Intro` → `Codebase` → `FVM` → `Git` → `Connection Test`). Persist completed state so restarting the app resumes at the incomplete step. | P0 |
| **ONB-3** | **Codebase Selection** | Native macOS directory picker. Validate the selected folder contains `pubspec.yaml` and a `lib/` directory. Reject invalid directories with an inline error. | P0 |
| **ONB-4** | **FVM Setup & Installation** | Detect existing `fvm` binary and `.fvmrc` / `.fvm/fvm_config.json`. If missing, provide a one-click install flow (via Homebrew or Dart pub global activate) with live console output, then run `fvm install` and `fvm use` for the project's pinned SDK. | P0 |
| **ONB-5** | **Git Setup & Validation** | Verify `git` binary, confirm repository root (`.git/`), detect active branch, remote origin URL, and authentication state (SSH key / credential helper). If no remote/repo exists, offer a guided init/remote-URL prompt. | P0 |
| **ONB-6** | **Initial Connection Test** | Run a non-destructive preflight checklist (`fvm flutter --version`, `git ls-remote --heads origin`, Android SDK/Gradle availability, Xcode CLI tools presence). Optionally validate Play Console / App Store Connect credentials if already provided. Show pass/warn/fail badges with remediation hints. | P0 |

### Module B: Dashboard

| ID | Requirement | Details & Edge Cases | Priority |
| :--- | :--- | :--- | :--- |
| **DSH-1** | **App Details Header** | Display project name (`pubspec.yaml` `name`), FVM status badge (active Flutter version, drift warning if global != pinned), and current app version (`versionName+buildNumber`). Add quick-open buttons for Finder and IDE. | P0 |
| **DSH-2** | **Git Graph History** | Compact, read-only commit graph showing recent commits (default last 30–50), branch/tag labels, commit hash, author, relative timestamp, and message. Support manual refresh and auto-refresh on workspace focus. Highlight uncommitted dirty files count. | P0 |
| **DSH-3** | **Environment Selector** | Global segmented control / dropdown for **`development`**, **`staging`**, and **`production`**. Switching environments dynamically binds flavor name, entry-point target (e.g., `lib/main_dev.dart`), `--dart-define` / `.env` file path, signing profile, and upload track defaults. | P0 |
| **DSH-4** | **Config Persistence & Validation** | Allow editing environment mappings inside a dedicated drawer/settings modal. Validate referenced `.env` files, flavor names, and keystore paths before enabling build buttons. | P0 |

### Module C: Quick Automation Actions

Every quick action displays a clear icon, tooltip, active environment badge, and disables conflicting concurrent actions (or queues them safely with a per-project lock). All actions stream live stdout/stderr logs and emit a macOS native notification on completion or failure.

| ID | Requirement | Details & Edge Cases | Priority |
| :--- | :--- | :--- | :--- |
| **AUT-1** | **Build APK (with Options)** | Trigger `fvm flutter build apk` with a compact options popover: build mode (`debug` / `profile` / `release`), split-per-ABI toggle, obfuscation + `--split-debug-info` path, custom `--dart-define` overrides, and post-build action (`Reveal in Finder` / `Copy Path`). | P0 |
| **AUT-2** | **Build & Upload Android** | Single primary action button paired with a track selector dropdown containing: **`internal`** (Internal Beta), **`beta`** (Closed/Open Beta), and **`production`**. Include an explicit **`All Tracks`** option (or sequential multi-track upload) to publish a single signed artifact across all selected tracks without rebuilding. Require confirmation dialog when `production` is selected. | P0 |
| **AUT-3** | **Build & Upload iOS (TestFlight)** | Execute clean archive + IPA export (`fvm flutter build ipa`) using the active environment's signing configuration/bundle ID, then upload to TestFlight via App Store Connect API (`xcrun altool` / `xcrun notarytool` / `fastlane pilot`). Validate Xcode provisioning profiles and API key before starting. | P0 |
| **AUT-4** | **Schedule Background APK Job** | Create/edit/toggle recurring or one-off scheduled APK builds (daily, weekly, or specific cron/date-time) bound to a specific project and environment. Register as a macOS `launchd` LaunchAgent so it runs even when Flautima is closed/quit. Persist last run status, duration, exit code, and log file path. Include a **Run Now** test button and **Cancel/Delete** control. | P0 |
| **AUT-5** | **Log Drawer & History** | Collapsible live log panel with search, copy-to-clipboard, cancel/kill running process (`SIGTERM` → `SIGKILL` fallback), and a build history table linking to previous logs and output artifacts. | P1 |

## 4. Data Contracts (Minimum Viable Schema)

### Environment Profile (`environments[]`)

```json
{
  "id": "staging",
  "label": "Staging",
  "flavor": "staging",
  "target": "lib/main_staging.dart",
  "dartDefineFile": "config/staging.json",
  "androidTrackDefault": "beta",
  "androidPackageName": "com.example.app.staging",
  "iosBundleId": "com.example.app.staging",
  "keychainCredentialRef": "com.flautima.signing.staging"
}
```

### Scheduled Background Job (`scheduledJobs[]`)

```json
{
  "id": "uuid-v4",
  "projectId": "uuid-v4",
  "environmentId": "staging",
  "enabled": true,
  "scheduleType": "calendar",
  "cronOrCalendarSpec": { "weekday": 1, "hour": 9, "minute": 0 },
  "buildOptions": { "mode": "release", "splitPerAbi": false, "obfuscate": false },
  "launchAgentLabel": "com.flautima.job.<uuid>",
  "lastRunAt": "ISO-8601 | null",
  "lastStatus": "success | failed | running | missed | never"
}
```

## 5. Non-Functional Requirements

* **Security:** Secrets (Play Console JSON key, App Store Connect `.p8` key, keystore passwords) must be read at runtime from macOS Keychain and masked in UI logs. Never write secrets into `launchd` `.plist` files or shell command strings visible via `ps`.
* **Reliability & Concurrency:** Enforce a per-project filesystem lockfile so a manual dashboard build and a background `launchd` job cannot corrupt the same `build/` or `.dart_tool/` directory simultaneously.
* **Performance:** Dashboard load time `< 1.5s` on warm launch. Git graph rendering must paginate/cap history so large repos remain responsive.
* **Error Handling:** Map common CLI failures (missing Xcode license, expired provisioning profile, FVM version mismatch, Gradle OOM, uncommitted changes warning) into human-readable actionable error cards alongside the raw terminal output.
* **Observability:** Write structured per-job logs under `~/Library/Logs/Flautima/jobs/<jobId>/<timestamp>.log` with automatic log rotation (e.g., retain last 30 runs per job).

## 6. Acceptance Criteria (MVP Release Gate)

1. A new user with a valid Flutter repo and no pre-installed FVM completes onboarding from Welcome → Connection Test Passed, with progress accurately resuming if Flautima is force-quit mid-setup.
2. Dashboard accurately displays project name, FVM status, `pubspec.yaml` version, and a scrollable Git commit graph matching `git log --graph`.
3. Switching between `development`, `staging`, and `production` updates the active build target, flavor, and default store track without requiring app restart.
4. Build APK produces a verified artifact matching selected options (`debug`/`release`, split-per-ABI) and sends a native notification on success or failure.
5. Android Build & Upload supports single-track (`internal`, `beta`, `production`) and multi-track/all-tracks upload from a single build artifact, with a mandatory confirmation gate before uploading to `production`.
6. iOS Build & Upload builds a signed IPA and successfully submits to TestFlight, displaying clear preflight failures if signing/API credentials are invalid.
7. A scheduled APK job executes successfully via `launchd` with Flautima completely quit (`Cmd+Q`), writes its log file, notifies the user upon completion, and surfaces its updated status when the app is reopened.

## 7. Milestones & Open Decisions

### Phased Rollout

* **Phase 1 (Core Foundation):** Onboarding wizard (ONB-1 to ONB-6), Dashboard header + Git graph (DSH-1, DSH-2), Environment config (DSH-3, DSH-4), Keychain wrapper.
* **Phase 2 (Local Build & Scheduler):** Build APK with options (AUT-1), Live log drawer & cancellation (AUT-5), `launchd` background APK scheduler (AUT-4).
* **Phase 3 (Store Release Pipelines):** Android multi-track upload (AUT-2) and iOS TestFlight upload (AUT-3) with preflight checks and production confirmation gates.

### Open Decisions to Lock Before Sprint 1

* `[ ]` **Desktop Framework:** Native Swift/SwiftUI (smallest binary, best `launchd`/Keychain integration) vs. Flutter Desktop / Tauri.
* `[ ]` **Upload Engine:** Direct vendor APIs vs. bundling/requiring `fastlane` (recommend confirming whether target teams already have `Gemfile`/Fastlane).
* `[ ]` **Version Bumping:** Should build & upload buttons auto-increment `buildNumber` in `pubspec.yaml` or read-only pass `--build-number`?
* `[ ]` **Multiple Projects:** Single active project in v1 or multi-project switcher sidebar?