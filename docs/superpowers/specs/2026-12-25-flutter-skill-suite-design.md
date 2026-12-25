# Dart & Flutter Engineering Guardrails Multi-Skill Suite Design

**Date:** 2026-12-25
**Target version:** Skill `1.4.0` (auditor `flutter_rails_audit` stays `2.2.0`; `contracts/guardrails-report.schema.json` unchanged)

## Intent and Why

`flutter/agent-plugins` and `dart-lang/skills` offer useful task-specific workflows for Dart and Flutter, but bundling 25+ micro-skills saturates agent context windows, several skills carry stale defaults (removed `synthetic-package` / `flutter_gen`, unverified `package:material_ui` imports), and several violate core engineering guardrails (missing `dispose()` in widget examples, `dart:io` in cross-platform Flutter UI code, blanket `dart fix --apply` / `// ignore_for_file: type=lint`, and mandatory MVVM/`ChangeNotifier`/`freezed`).

This design evolves `flutter-engineering-guardrails` from a single monolithic skill into a curated **9-skill suite** (1 core + 8 self-contained specialist skills under `skills/`), authored from scratch under MIT, updated for Dart 3.13 / Flutter 3.50+, and aligned with rails R0–R11.

## Goals, Non-Goals, and Anti-Goals

### Goals
- Provide sharp, auto-discoverable triggers for common Flutter and pure-Dart tasks without saturating agent context.
- Absorb the valuable workflows from official Dart/Flutter task areas, giving Rust/FFI bridges (`flutter_rust_bridge`, `dart:ffi`, `ffigen`, Native Assets) their own dedicated high-visibility specialist skill (`flutter-rust-and-ffi`).
- Keep every specialist skill under `skills/<name>/SKILL.md` self-contained (zero relative links escaping its folder) so it works identically when symlinked, junctioned, or copied as a standalone sibling skill.
- Preserve full backwards compatibility for existing `flutter-engineering-guardrails` installations, invocations, CLI flags, report schemas, and `flutter_rails_audit`.
- Install all 9 skills by default via `install.sh` and `install.ps1`, with opt-in `--core-only`, `--skill <csv>`, and `--list-skills` controls.
- Enforce frontmatter, self-containment, version parity, and installer roster parity automatically via `.github/scripts/verify-repo.py` and `.github/workflows/skill-ci.yml`.

### Non-Goals
- Modifying `flutter_rails_audit` rules, CLI contracts, `tool/pubspec.lock`, or `contracts/guardrails-report.schema.json`.
- Replacing the core skill's `modes/` or `references/` structure.
- Adding a plugin marketplace manifest or runtime hook system.

### Anti-Goals
- Copying BSD-3-Clause prose verbatim from `flutter/agent-plugins` or `dart-lang/skills`.
- Reproducing upstream defects: undisposed controllers, `dart:io` in UI/Web code, hardcoded secrets, silent `null` on HTTP failure, `// ignore_for_file: type=lint`, unasked repo-wide `dart fix --apply`, or forcing one architecture/router/mocking library against R2.
- Assuming `package:material_ui` or any decoupled UI package without checking `pubspec.yaml` and the resolved SDK (R0a).

## Approaches Considered

| Approach | Summary | Trade-off | Decision |
| --- | --- | --- | --- |
| **Option 1 (Refined): Core + 8 Specialists** | Keep `flutter-engineering-guardrails` at root; add 8 focused skills in `skills/` (giving Rust/FFI its own specialist separate from `dart-cli`) | ~3x less prompt noise than 25 micro-skills, first-class discovery and depth for Rust/FFI bridges, zero rail conflicts | **Selected** |
| Option 2: 14–16 Atomic 1:1 Skills | One skill per upstream workflow | Finest triggers, but pushes skill listings back toward context truncation and raises maintenance cost | Rejected |
| Option 3: 4–5 Broad Role Skills | Group everything into core, Dart, UI, testing, data | Minimal listing footprint, but triggers for `l10n.yaml`, `ffigen`, deep links, or Rust bridges become too vague | Rejected |

## Skill Roster (9 Skills)

| Skill | Scope | Primary Coverage |
| --- | --- | --- |
| `flutter-engineering-guardrails` *(root)* | Core (Dart & Flutter) | Rails R0–R11, modes (`audit`, `implement`, `refactor`, `deep-refactor`), `flutter_rails_audit`, `gate`, `watch`, `rules`, `explain`, `doctor`, `init` |
| `flutter-layout-and-previews` | Flutter UI | Adaptive/responsive layout (`LayoutBuilder`, `MediaQuery.sizeOf`, `Display` API), constraint/overflow debugging (MCP + CLI), `@Preview` / `MultiPreview` / `PreviewThemeData` |
| `flutter-routing` | Flutter UI | R2-aware navigation, `go_router`, `StatefulShellRoute.indexedStack`, path URL strategy, Android/iOS deep links, `adb`/`xcrun` verification |
| `flutter-localization` | Flutter UI | `flutter_localizations` + `intl`, `l10n.yaml` without `synthetic-package`, direct `lib/l10n/` imports, R0a-aware delegates, ARB/ICU plurals and selects |
| `flutter-testing` | Dart & Flutter | `package:test`, `package:checks`, `WidgetTester` (leak-free examples), R2-aware mocking (`mockito` `@GenerateNiceMocks`, `mocktail`, fakes), `integration_test` + MCP, LCOV coverage |
| `flutter-data-and-networking` | Dart & Flutter | Injected/closed `http.Client`, timeouts, no `dart:io` in UI/Web, manual `dart:convert` + pattern matching, `Isolate.run`/`compute`, cached `FutureBuilder` futures |
| `dart-modern-idioms` | Pure Dart | Dart 3.13 primary constructors & concise `new`/`factory` syntax, pattern matching & `sealed` ADTs, strict types & error handling, `pub` conflict hygiene, Effective Dart `///` + `{@example}` |
| `dart-cli` | Pure Dart | Dart CLIs without `exit(N)`, `CommandRunner<int>`, POSIX exit codes, `stdout`/`stderr` separation, signal teardown, AOT resilience, subprocess safety, `package:path`/`package:file` |
| `flutter-rust-and-ffi` | Dart/Flutter + Native | `flutter_rust_bridge` (codegen parity, `#[frb(sync)]` vs async/Tokio, `RustAutoOpaque`/`RustOpaque`, `Result`, `StreamSink`, WASM/COOP/COEP, Release parity), `package:ffigen`, raw `dart:ffi` (`NativeFinalizer`), Native Assets (`hook/build.dart`, `hook/link.dart`, `record_use`), and `Pigeon`/`MethodChannel` boundary selection |

## Distribution, Validation, and Versioning

- **Installers (`install.sh` & `install.ps1`):** Install all 9 skills by default into `.agents/skills/<skill>/`, symlink/junction (or `--copy`) to each detected harness, and write `.install-manifest` inside each canonical folder with `repo=brunoulis/flutter-engineering-guardrails`. Support `--core-only` / `-CoreOnly`, `--skill <csv>` / `-Skill <csv>`, `--list-skills` / `-ListSkills`, and corresponding `FLUTTER_RAILS_CORE_ONLY` / `FLUTTER_RAILS_SKILLS` environment variables. Run `--with-tool` only when `flutter-engineering-guardrails` is selected. `--uninstall` removes only managed skills matching the selection (all 9 by default).
- **Validator (`.github/scripts/verify-repo.py`):** Discover `skills/*/SKILL.md`, validate Agent Skills frontmatter (`name` == dir, `^[a-z0-9-]+$`, non-empty `description` <= 1024 chars, `license: MIT`, `metadata.version` synced with root, `metadata.family: engineering-guardrails`), forbid local Markdown links escaping a companion skill directory, and enforce roster parity across `skills/`, `install.sh`, and `install.ps1`.
- **CI (`.github/workflows/skill-ci.yml`):** Verify default 9-skill install + uninstall, `--list-skills` / `-ListSkills`, `--core-only` / `-CoreOnly`, and `--skill` / `-Skill` subsets on both POSIX and Windows runners.
- **Versioning:** Bump skill version `1.3.0` → `1.4.0` in root `SKILL.md`, all 8 `skills/*/SKILL.md`, `README.md`, and `tool/lib/src/report.dart`. Keep auditor version at `2.2.0`.
