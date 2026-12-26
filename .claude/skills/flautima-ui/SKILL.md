---
name: flautima-ui
description: UI rules for the Flautima macOS app - design tokens, shared widgets, keyboard and screen reader support, progress, errors and undo. Use when adding or changing anything under lib/ui, including pages, dialogs, buttons, forms, colors, text styles or shortcuts.
---

# Flautima UI

The parts of `docs/skills/ui-ux-app-developer-2026-design-trends-skill-v3.md`
that fit a dark-only Flutter macOS app. Read that file for background only: its
CSS, server, Wasm, Feature-Sliced and AI advice does not apply here, and its
statistics are unverified, so do not quote them.

## Tokens

`lib/ui/tokens.dart` is the only place for raw values. `lib/ui/theme.dart`
exports it and holds the component styles.

| Need | Use |
| --- | --- |
| Color | `Palette.*` by role. Edges of controls: `controlBorder`; cards and dividers: `border` |
| Font size | `AppText.caption` 11, `small` 12, `body` 13, `strong` 14, `title` 16, `heading` 20, `display` 24 |
| Corners | `AppRadius.xs` 4, `sm` 6, `md` 8, `lg` 12, `xl` 16, `full` |
| Spacing | `AppSpace.xs` 4, `sm` 8, `md` 12, `lg` 16, `xl` 24, `xxl` 32 |
| Animation | `AppMotion.quick(context)`, which respects Reduce Motion |
| Delete or publish button | `dangerButtonStyle` |

A new color role goes into `Palette` and into the contrast lists of
`test/design_tokens_test.dart`. That test also fails on raw values in `lib/ui`.

## Shared widgets (`lib/ui/widgets/`)

- `PageScaffold`: every page's title, one-line subtitle and actions
- `Pressable`: anything clickable that is not a Material button; never a bare
  `InkWell`. Pass `selected`, `expanded` or `exclusive` where they apply
- `IconAction`: icon-only button; the tooltip is also its spoken name
- `LabeledField`: a text field or dropdown with its label
- `showNotice`: short results, with `onUndo` where the action can be reversed
- `KeyBindings`: shortcuts; they turn off while a dialog is open
- `ElapsedText`: running times
- `ShellNav.maybeOf(context)?.open(...)`: go to another page or Settings section

## Rules

1. One main task per screen, with one filled button for it. Others are outlined
   or text buttons.
2. Always show state: loading, queued, running, done, failed, saved, unsaved.
3. Status needs an icon or text, never color alone.
4. Put an error next to what caused it, say how to fix it, and link there.
   `showNotice` is not for form errors.
5. Confirm destructive or public actions, and offer Undo when it is possible.
6. Say what happens in the user's words. Technical names (launchd, SIGTERM) go
   under Details.
7. Everything works with the keyboard alone, and nothing needs a drag.
8. No endless animations while a build runs: they redraw constantly and drain
   the battery. Use a still icon with `ElapsedText`.
9. Show the essentials first and the rest on request.

## Before you finish

- [ ] `flutter analyze` and `flutter test` pass
- [ ] The page fits at 1080×720 (add it to the sweep in `test/pages_test.dart`)
- [ ] Tab order is sensible and the focus ring is visible
- [ ] Empty, loading and failed states exist
