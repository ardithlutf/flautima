# Flautima

macOS desktop app (Flutter, dark only) that builds, uploads and schedules Flutter
app releases. No third-party runtime dependencies; keep it that way.

- Check: `flutter analyze` and `flutter test`. Run: `flutter run -d macos`.
- `lib/models` data, `lib/services` files/processes/Keychain/launchd, `lib/core`
  controllers, `lib/ui` widgets. UI talks to `AppController`, not to services
  that change things.
- Changing anything in `lib/ui`: use the `flautima-ui` skill first. Never write
  raw colors, font sizes or radii there; use `lib/ui/tokens.dart`.
- `docs/skills/flautima-project-setup.md` ships inside the app and is tested.
  Do not move it without updating `pubspec.yaml` and `SkillExportService`.
- Tests must not touch the real `~/Library` (see `test/flutter_test_config.dart`).

## graphify

This project has a knowledge graph at graphify-out/ with god nodes, community structure, and cross-file relationships.

Rules:
- For codebase questions, first run `graphify query "<question>"` when graphify-out/graph.json exists. Use `graphify path "<A>" "<B>"` for relationships and `graphify explain "<concept>"` for focused concepts. These return a scoped subgraph, usually much smaller than GRAPH_REPORT.md or raw grep output.
- If graphify-out/wiki/index.md exists, use it for broad navigation instead of raw source browsing.
- Read graphify-out/GRAPH_REPORT.md only for broad architecture review or when query/path/explain do not surface enough context.
- After modifying code, run `graphify update .` to keep the graph current (AST-only, no API cost).
