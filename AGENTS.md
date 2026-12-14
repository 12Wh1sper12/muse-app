# muse repository instructions

`muse` is a local-first Flutter client with a pure Dart engine. Before making a
code change, read [`docs/CONTEXT_INDEX.md`](docs/CONTEXT_INDEX.md) and open
only the module slice needed for the task. Read
[`docs/PROJECT_MAP.md`](docs/PROJECT_MAP.md) when the change crosses more than
one subsystem or changes an architecture rule.

## Source of truth

- Current behavior is defined by `app/lib/` and its tests in `app/test/`.
- `docs/DESIGN.md` is deprecated: it records the current V3.1 look for
  reference only and does not constrain UI work.
- `docs/CONTEXT_INDEX.md` is the task-scoped reading map and current repository
  snapshot.
- `app/build/`, `app/.dart_tool/`, and generated files (`app_database.g.dart`)
  are build or generated artifacts; do not edit generated files by hand.

## Boundaries that matter

- `app/lib/core/` stays pure Dart and must not import Flutter UI libraries.
- `app/lib/ui/theme/` and `app/lib/ui/components/` stay pure presentation and
  must not import `api.dart`, `api/`, `business.dart`, `models.dart`,
  `application/`, or `core/`.
- UI calls the application/data boundary through `app/lib/business.dart`,
  `app/lib/application/`, `app/lib/api.dart`, and `app/lib/api/`.
- A schema change must update the migration chain, backup export/import, and a
  round-trip or migration test. Do not edit `app_database.g.dart` by hand.
- A UI change should add or update a focused behavior test when the behavior
  is testable without a device. Visual values (colors, sizes, spacing,
  typography, motion timings) are not a test contract.

## Validation

From `app/`, use `flutter test --no-pub test/<focused_file>.dart` while
iterating. Run `flutter test --no-pub --concurrency=4 --enable-vmservice --no-dds`
and `flutter analyze --no-pub --no-fatal-infos` for cross-module or delivery
work. Do not build an APK unless the user asks for an installable artifact.
Update the current snapshot in `docs/CONTEXT_INDEX.md` when schema, test
status, commands, or module boundaries change.
