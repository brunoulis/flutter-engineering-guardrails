<div align="center">

<img src="assets/logo.gif" alt="Flutter Engineering Guardrails logo: a pixel-art miner in a mine cart with the Flutter logo" width="480">

# Dart & Flutter Engineering Guardrails

*Rails to prevent mistakes, not rails to impose style.*

[![CI](https://github.com/brunoulis/flutter-engineering-guardrails/actions/workflows/skill-ci.yml/badge.svg)](https://github.com/brunoulis/flutter-engineering-guardrails/actions/workflows/skill-ci.yml)
![Skill v1.4.0](https://img.shields.io/badge/skill-v1.4.0-02569B?style=flat-square)
![Auditor v2.2.0](https://img.shields.io/badge/auditor-v2.2.0-0175C2?style=flat-square)
![Tool Dart >=3.13](https://img.shields.io/badge/tool%20Dart-%3E%3D3.13-13B9FD?style=flat-square)
[![License: MIT](https://img.shields.io/badge/license-MIT-green?style=flat-square)](LICENSE)

[Quick Start](#quick-start) · [Modes & Philosophy](#modes--philosophy) · [Workflows](#pure-dart--flutter-workflows) · [Audit Tool](#structural-audit-tool-flutter_rails_audit) · [CI & Config](#ci-baselines--project-profile) · [Memory Safety](#memory-safe-execution) · [Repository Map](#repository-map)

</div>

---

Portable AI agent skill for **writing, auditing, and refactoring Dart and Flutter code**—from pure-Dart libraries, packages, CLI tools, and services to Flutter applications—paired with **`flutter_rails_audit`**, a read-only structural auditor built on `package:analyzer` for guardrail rules no lint covers. The historical ID/folder remains `flutter-engineering-guardrails` so existing installations and invocations continue working.

- **Pure Dart is first-class** — CLI tools, libraries, and services never pull in Flutter, widgets, state frameworks, or `flutter_lints`.
- **Evidence before opinion** — grounded in official language/API docs, real technical discussions, and executable counterexamples; findings distinguish confirmed defects from heuristic leads.
- **Token-efficient routing** — [`SKILL.md`](SKILL.md) stays compact and loads only the references required for the current task.
- **Strictly non-destructive defaults** — read-only audits never edit files, and the skill never runs `git commit`, `dart fix --apply`, or `flutter pub upgrade` on its own.
- **RAM-safe execution** — bundled wrappers cap the Dart VM heap, lower CPU priority, and gracefully downgrade to syntax-only analysis under memory pressure.

For **Dart-only work**, start with [language and API contracts](references/dart-quality-and-types.md), [async, resources, and I/O](references/dart-async-and-io.md), and [Dart research and tests](references/dart-evidence.md). Flutter UI/state guidance loads only when applicable.

```mermaid
flowchart LR
    Prompt["Task or Prompt"] --> Skill["SKILL.md"]
    Skill --> Scope["Package Scope (Pure Dart vs Flutter)"]
    Scope --> Mode["Mode (audit / implement / refactor / deep-refactor)"]
    Mode --> Refs["On-demand references/"]
    Refs --> Checks["SDK Checks + flutter_rails_audit"]
```

## Quick Start

### One-command universal install

No Node.js, npm, or full git clone is required (~350 KB lightweight payload). The installer stores one canonical copy and creates symlinks (POSIX) or NTFS junctions (Windows) for every detected AI harness.

**macOS / Linux / WSL:**

```sh
curl -fsSL https://raw.githubusercontent.com/brunoulis/flutter-engineering-guardrails/main/install.sh | sh
```

**Windows (PowerShell):**

```powershell
irm https://raw.githubusercontent.com/brunoulis/flutter-engineering-guardrails/main/install.ps1 | iex
```

Auto-detects Claude Code, Codex, Antigravity (universal `~/.agents/skills`), Cursor, Gemini CLI, OpenCode, Windsurf, GitHub Copilot, Hermes Agent, Roo Code, and Cline. Installs all **9 skills** (core + 8 specialists) by default. Add `--project .` (or `$env:FLUTTER_RAILS_SCOPE="project"`) for a project-local install, `--core-only` for just `flutter-engineering-guardrails`, `--skill <csv>` to pick specific skills, `--list-skills` to list the suite, `--agent <list>` to select harnesses, `--with-tool` to prepare `tool/` lazily when free RAM >= 768 MB, `--dry-run` to preview, and `--uninstall` to remove only managed files. See [INSTALL.md](INSTALL.md) for all flags, `npx skills`, manual/multi-agent setup, updates, and uninstall details.

### First audit run

```sh
# Recommended RAM-safe wrapper (auto heap cap, nice priority, auto --no-resolve on low RAM)
<skill>/scripts/run-audit.sh --root .

# Scoped JSON report
<skill>/scripts/run-audit.sh --root . --path lib --path test --format json --output flutter-rails-audit.json
```

<details>
<summary><strong>Requirements, offline tool prep &amp; ripgrep installation</strong></summary>

| For | Requirement |
| --- | --- |
| Skill instructions & references | Any supported harness (Claude Code, Codex/Antigravity, Cursor, Gemini CLI, OpenCode, Windsurf, GitHub Copilot, Hermes Agent, Roo Code, Cline). Plus `git` if cloning manually. |
| Running project checks (`format`, `analyze`, `test`) | Project-compatible Dart SDK; Flutter SDK only for Flutter packages. |
| Bundled audit tool (`tool/`) | Dart `>=3.13.0 <4.0.0` (standalone or bundled with Flutter) plus its locked dependencies. This does **not** impose a minimum SDK on the audited project. |
| Fallback heuristic search (recommended) | [ripgrep](https://github.com/BurntSushi/ripgrep) (`rg`) on `PATH`; falls back to `git grep` if unavailable. |
| Richer diagnostics (optional) | Dart/Flutter MCP server. |

**Prepare `tool/` ahead of time (offline-ready):**

The first `dart run` fetches dependencies automatically. To resolve them in advance (needs network once, writes only inside `tool/`):

```sh
dart pub get --directory tool
dart run tool/bin/flutter_rails_audit.dart --help
cd tool && dart test
```

**Install ripgrep** (used by fallback searches in [references/refactor-audit.md](references/refactor-audit.md)):

| Platform | Command |
| --- | --- |
| Windows | `winget install --id BurntSushi.ripgrep.MSVC --exact` (or `choco install ripgrep` / `scoop install ripgrep`) |
| macOS | `brew install ripgrep` |
| Debian / Ubuntu | `sudo apt install ripgrep` |
| Fedora | `sudo dnf install ripgrep` |
| Arch | `sudo pacman -S ripgrep` |

Confirm in a **new** terminal with `rg --version` (more options in the [ripgrep installation guide](https://github.com/BurntSushi/ripgrep#installation)).

Official skill discovery docs: [Claude Code](https://code.claude.com/docs/en/skills) · [Codex](https://learn.chatgpt.com/docs/build-skills) · [Hermes Agent](https://hermes-agent.nousresearch.com/docs/user-guide/features/skills/).

</details>

## Skill Suite (9 Skills)

Alongside the core `flutter-engineering-guardrails` skill (rails R0–R11, modes, and `flutter_rails_audit`), the repository ships 8 self-contained specialist skills under [`skills/`](skills/) authored fresh under MIT and aligned with Dart 3.13 / Flutter 3.50+ and R0–R11:

| Skill | Scope | Focus |
| --- | --- | --- |
| [`flutter-engineering-guardrails`](SKILL.md) | Core (Dart & Flutter) | Rails R0–R11, modes (`audit`, `implement`, `refactor`, `deep-refactor`), `flutter_rails_audit` / `gate` / `watch` |
| [`flutter-layout-and-previews`](skills/flutter-layout-and-previews/SKILL.md) | Flutter UI | Adaptive layouts (`LayoutBuilder`, `MediaQuery.sizeOf`, `Display` API), constraint/overflow debugging (MCP + CLI), `@Preview` / `MultiPreview` |
| [`flutter-routing`](skills/flutter-routing/SKILL.md) | Flutter UI | R2-aware `go_router`, `StatefulShellRoute.indexedStack`, path URL strategy, Android/iOS deep links, `adb`/`xcrun` verification |
| [`flutter-localization`](skills/flutter-localization/SKILL.md) | Flutter UI | `flutter_localizations` + `intl`, `l10n.yaml` without `synthetic-package`, direct `lib/l10n/` imports, R0a-aware delegates, ARB/ICU plurals & selects |
| [`flutter-testing`](skills/flutter-testing/SKILL.md) | Dart & Flutter | `package:test`, `package:checks`, leak-free `WidgetTester` tests, R2-aware mocking (`mockito`, `mocktail`, fakes), `integration_test` + MCP, LCOV |
| [`flutter-data-and-networking`](skills/flutter-data-and-networking/SKILL.md) | Dart & Flutter | Injected/closed `http.Client`, timeouts, no `dart:io` in UI/Web, `dart:convert` + pattern matching, `Isolate.run`/`compute`, cached futures |
| [`dart-modern-idioms`](skills/dart-modern-idioms/SKILL.md) | Pure Dart | Dart 3.13 primary constructors & concise `new`/`factory`, pattern matching & `sealed` ADTs, strict types, `pub` conflicts, Effective Dart `///` + `{@example}` |
| [`dart-cli`](skills/dart-cli/SKILL.md) | Pure Dart | CLIs without `exit(N)`, `CommandRunner<int>`, POSIX exit codes, signals, AOT, subprocess safety, `package:path`/`package:file` |
| [`flutter-rust-and-ffi`](skills/flutter-rust-and-ffi/SKILL.md) | Dart/Flutter + Native | `flutter_rust_bridge` (codegen parity, `#[frb(sync)]` vs async/Tokio, `RustAutoOpaque`/`RustOpaque`, `Result`, `StreamSink`, WASM/COOP/COEP, Release parity), `package:ffigen`, raw `dart:ffi`, Native Assets (`hook/build.dart`, `hook/link.dart`, `record_use`), and `Pigeon`/`MethodChannel` selection |

## Modes & Philosophy

### Task modes

| Mode | Primary outcome | Edits code? | Example agent prompt |
| --- | --- | --- | --- |
| `audit` | Evidence-backed findings and ranked backlog | **No** | *"Use `flutter-engineering-guardrails` in **audit** mode to review this project. Do not modify code."* · *"Review this Dart CLI/library: public types, parsing, async shutdown and I/O contracts. It has no Flutter dependency."* |
| `implement` | Minimal feature or bug fix plus tests | Yes | *"**implement** mode: add the new screen following our Provider/ViewModel setup."* |
| `refactor` | Behavior-preserving change to a bounded area | Yes | *"**refactor** mode: improve this screen without changing its behavior; write tests first."* |
| `deep-refactor` | Architecture assessment and staged migration plan | Only when requested | *"**deep-refactor** mode: compare extracting features, adding layers, or leaving it as is. I want the analysis first."* |

### Non-negotiable rails (R0–R11)

**Correctness, security, lifecycle, and tests are hard constraints;** architecture, layer count, widget types, and folder layout are decided with evidence. See [engineering-guide.md](engineering-guide.md) for the complete contract and [references/sources-and-rationale.md](references/sources-and-rationale.md) for attributions and limits.

| Group | Rails | Summary |
| --- | --- | --- |
| Grounding & contracts | R0, R0a, R1, R2 | Verify actual SDK/resolved dependency versions via official docs; preserve public API, subclassing, I/O, and UX contracts; follow existing project conventions. |
| Ownership & async | R3, R4, R5 | One owner per state/controller/stream/timer/future/cache; guard cancellation, errors, disposal, and stale results; avoid premature abstraction layers. |
| UI, perf & safety | R6, R7, R8 | Respect constraints, accessibility, focus, and text scaling (never `kIsWeb` as a screen-width breakpoint); measure before optimizing; no hardcoded secrets or blind JSON trust. |
| Change & proof | R9, R10, R11 | Minimal, scoped diffs separated by intent; report commands actually run and honest failures; explain *why*, alternatives rejected, and rollback risks. |

## Pure Dart & Flutter Workflows

Use the affected package's SDK and existing scripts, with dependencies prepared separately.

**Pure-Dart package** (run from package root; include `bin` for CLI changes):

```sh
dart format --output=none --set-exit-if-changed lib test
dart analyze
dart test
```

**Flutter package:**

```sh
dart format --output=none --set-exit-if-changed lib test
flutter analyze --no-pub
flutter test --no-pub
dart fix --dry-run
```

> [!NOTE]
> `flutter analyze` exits non-zero even on *info* diagnostics (pass `--no-fatal-infos` to change that), whereas `dart analyze` does not fail on infos by default. Read the output before concluding there are errors. None of these commands modify source files.
>
> Pass only existing directories to `dart format`. To adopt extra lints, start from the [Dart template](templates/analysis_options_dart.yaml) (`package:lints`) or [Flutter template](templates/analysis_options.yaml) (`flutter_lints`)—check installed versions, preserve existing settings, and measure the baseline first (see [references/quality-gates-and-ci.md](references/quality-gates-and-ci.md)). Neither template auto-installs dependencies or migrates code.

## Structural Audit Tool (`flutter_rails_audit`)

`flutter_rails_audit` parses every non-generated `.dart` file with `package:analyzer` so it understands class ownership and disposal rather than matching raw text. When the package has resolved dependencies (`.dart_tool/package_config.json`) it resolves types (`--no-resolve` forces syntax-only); `--score` adds the per-dimension Anti-Slop Score (not summed). It is strictly read-only and never edits the audited project.

```sh
# Recommended RAM-safe wrapper (prefers compiled AOT binary in bin/)
<skill>/scripts/run-audit.sh --root . --format agent
<skill>/scripts/run-audit.sh --root . --changed --format agent
<skill>/scripts/run-audit.sh --root . --format pr
<skill>/scripts/run-audit.sh watch --root . --changed-base HEAD --interval-ms 1000
<skill>/scripts/run-audit.sh --root . --path lib --path test --format json --output flutter-rails-audit.json

# Executable done-check (format, analyze, test, UnimplementedError, audit, test-count ratchet)
<skill>/scripts/run-audit.sh gate --root .
<skill>/scripts/run-audit.sh gate --root . --repeat 3 --skip format

# Project rules learned from user corrections (stored in dart/RULES.md)
<skill>/scripts/run-audit.sh rules --root .
<skill>/scripts/run-audit.sh rules --root . --add "Return typed errors instead of dynamic."

# Rule playbooks, environment diagnostics, and project config setup
<skill>/scripts/run-audit.sh explain undisposed-controller
<skill>/scripts/run-audit.sh doctor --root .
<skill>/scripts/run-audit.sh init --root . --dry-run

# Optional shared family report export (contracts/guardrails-report.schema.json)
<skill>/scripts/run-audit.sh --root . --format guardrails --output report.json

# Direct invocation (also supports --low-memory and --max-memory-mb <MB>)
dart run <skill>/tool/bin/flutter_rails_audit.dart --root . --low-memory
```

**Fast incremental loop & agent output:**
- `--format agent` emits compact grouped findings (`P1  rule path:lines -> minimal check`), hides `P3` items unless `--verbose` is passed, shows a one-line `rules:` reminder when `dart/RULES.md` exists, and prints a `fail-on` verdict.
- `--format pr` renders a compact GitHub PR Markdown comment table for both `audit` and `gate`.
- `watch` polls changed `.dart` files (falling back to `--path` scopes outside Git), prints compact agent output on cycle 1, and prints only finding deltas thereafter (`--interval-ms`, `--once`, `--max-cycles`).
- `--format guardrails` exports the shared family v1 schema ([contracts/README.md](contracts/README.md)); empty scopes, parse errors, skipped files, and incremental `--changed` runs report `INCOMPLETE` with explicit omissions, and `runtime-tests` stays `UNVERIFIED`.
- `--changed` / `--changed-base REF` scans only non-generated `.dart` files changed against `REF` (default `HEAD`, including untracked files and unborn `HEAD`). It cannot be combined with `--write-baseline`.
- `gate` enforces `format`, `analyze` (errors and warnings fail; `info` notices are listed and counted, not blocking), `test` (with `--repeat N` intermittent detection), `source` parsing, AST `UnimplementedError` detection (`unfinished`), `audit`, a `test-count` ratchet backed by `.flutter-guardrails/gate-baseline.json` (merged with `HEAD`; pass `--no-update-baseline` for parallel worktree workers or read-only CI), optional `--write-scope GLOB` + `--base REF` ownership checks, and 3-change `stalled:` detection (`.flutter-guardrails/gate-history.jsonl`).
- `rules` manages `- ` bullets in `dart/RULES.md` (with `--add` deduplication and `text`/`json` output).
- `explain` lists every rule or prints one rule's full playbook (*why*, *keep*, *minimal*, *structural*, *verify*).
- `doctor` checks the auditor runtime mode (`aot`/`jit`), Dart, Flutter, Git, `ripgrep`, `pubspec.yaml`, `.flutter-rails.yaml`, baseline, and rules.
- `init` generates a validated `.flutter-rails.yaml` tailored to pure Dart vs Flutter packages (`--dry-run`, `--force`).
- Existing flag-only invocations (`flutter_rails_audit --root . --format json`) remain fully backwards-compatible.

### Rules checked

| Rule | Priority | Flags | Deliberately ignores |
| --- | --- | --- | --- |
| `setstate-async-callback` | P1 resolved · P2 syntax only | Calls bound to Flutter `State.setState` with an async closure or provable non-null `Future` callback result (including tear-offs) | Resolved unrelated methods, dynamic receivers, synchronous `void` callbacks |
| `undisposed-controller` | P2 | Fields a class fills with a disposable (`TextEditingController`, `ScrollController`, `PageController`, `AnimationController`, `TabController`, `FocusNode`, `ValueNotifier`, …) with no `.dispose()` or reference in `dispose()`/`close()`/`onClose()` | Constructor-injected controllers; disposal via `?.`, cascades, or iterated lists in `dispose()` |
| `controller-created-in-build` | P2 | Disposables constructed inside `build()`, including replacing a field disposed later | Lazy `field ??= ...`; assignment immediately preceded by direct `.dispose()` in the same block |
| `future-created-in-build` | P2 | `FutureBuilder(future: load())` / `StreamBuilder(stream: watch())` created inside `build()` | Stored fields, `_f ??= load()`, builders outside `build()` |
| `return-in-finally` | P2 | A `return` exiting cleanup in the current function that can replace a pending error or result | Returns inside nested functions |
| `uncancelled-periodic-timer` | P2 | `Timer.periodic` stored in a variable/field and never cancelled, or discarded without cancelling itself | `cancel()` on holder, references in `dispose()`, `timer.cancel()` inside callback, returned/passed timers |
| `mixed-navigation-styles` | P2 | More than one of `Navigator.*`, `Get.to/off/back…`, and `go_router` (`context.go/push/pop…`, `GoRouter.of`) in scope | A single navigation API |
| `filewide-lint-suppression` | P3 | `// ignore_for_file:` comments | Same text inside strings |
| `large-dart-file` | P3 | Files over `--large-file-lines` (default `700`) | — |

> [!NOTE]
> Findings are **heuristic leads**, not confirmed bugs—they do not verify every Dart contract covered by the skill. See [references/refactor-audit.md](references/refactor-audit.md) for full rule semantics, evidence bases (`syntax-tree` vs `resolved-types`), and `rg` / `git grep` fallback patterns when the tool cannot run.

## CI, Baselines & Project Profile

```sh
# Freeze existing debt once (review separately), then fail only on NEW P1+ findings
dart run <skill>/tool/bin/flutter_rails_audit.dart --root . --write-baseline .rails-baseline.json
dart run <skill>/tool/bin/flutter_rails_audit.dart --root . --baseline .rails-baseline.json --fail-on P1 --format sarif --output rails.sarif
```

Pass `--strict` to exit `2` when files contain syntax errors (incomplete audit), even if no finding reaches `--fail-on`. Exit codes: `0` ok · `1` findings reached `--fail-on` · `2` incomplete audit (`--strict`) · `64` usage error · `74` I/O error. See [references/quality-gates-and-ci.md](references/quality-gates-and-ci.md) for CI integration patterns.

- **Project profile (`.flutter-rails.yaml`):** Copy [templates/project-profile.yaml](templates/project-profile.yaml) to your project root as `.flutter-rails.yaml` and adapt its values. It is a contract for humans and agents; its optional `rules:` section (viewmodel base class, forbidden imports, forbidden types) is also checked by `flutter_rails_audit` as heuristic leads (`project-*`). It takes precedence over generic recommendations except for security/correctness issues. The template's Flutter Web / Provider / responsive-breakpoint values are illustrative—replace them with your project's real contract.
- **Persistent agent rule:** Copy [templates/always-on-agent-rule.md](templates/always-on-agent-rule.md) into `AGENTS.md`, `CLAUDE.md`, or equivalent host configuration to keep these rules active in every review.

## Memory-Safe Execution

Both installers and the audit wrappers (`scripts/run-audit.sh`, `scripts/run-audit.ps1`) inspect live system RAM and select a conservative profile automatically (details in [INSTALL.md](INSTALL.md)):

| Profile | Condition | Dart VM heap cap | Default type resolution | Recommended `-j` |
| --- | --- | --- | --- | --- |
| `low` | Free `< 2048 MB` **or** total `<= 8192 MB` | 256–512 MB | Off (`--no-resolve`) | 1 |
| `medium` | `2048–6143 MB` free and total `> 8192 MB` | 512–1024 MB | On | 2 |
| `high` | Free `>= 6144 MB` and total `> 8192 MB` | 1024–2048 MB | On | 4 |

The wrapper prefers a fresh native AOT binary at `bin/flutter_rails_audit[.exe]` (compiled automatically by `--with-tool`, skipping JIT startup overhead) and falls back to `dart --old_gen_heap_size=...` otherwise. Under AOT, `flutter_rails_audit` locates the Dart SDK automatically via `DART_SDK`, `FLUTTER_ROOT`, or `dart`/`flutter` on `PATH` so full type resolution works without falling back to JIT. It lowers CPU priority (`nice -n 10` on POSIX), refuses to start below 384 MB free RAM (exit `75`, pointing to `rg`/`git grep` fallbacks), keeps all notices on `stderr` so JSON/SARIF/agent `stdout` stays valid, and passes `--max-memory-mb` so `flutter_rails_audit` downgrades from resolved analysis to syntax-only if RSS crosses the soft budget (skipped for `rules` and `--help`).

## Repository Map

| Path | Purpose |
| --- | --- |
| [`SKILL.md`](SKILL.md) | Compact core entry point, core contract, and companion skill roster |
| [`skills/`](skills/) | 8 self-contained specialist skills (Flutter UI/routing/l10n/testing/data, pure-Dart idioms/CLI, and Rust/FFI bridges) |
| [`modes/`](modes/) | Compact per-mode workflows (`audit`, `implement`, `refactor`, `deep-refactor`) loaded one at a time |
| [`engineering-guide.md`](engineering-guide.md) | Non-negotiable rails (R0–R11), version-aware dependency policy, modes, and reference routing table |
| [`references/`](references/) | Focused on-demand guides for Dart language/API contracts, async/I/O, discovery, architecture, Flutter UI/state, native bridges, refactoring, testing, CI, and evidence |
| [`templates/`](templates/) | Project profile, audit/refactor/review formats, prompts, always-on rule snippet, separate Dart/Flutter `analysis_options`, and opt-in [subagent templates](templates/subagents/README.md) |
| [`scripts/`](scripts/) | RAM-safe audit wrappers (`run-audit.sh`, `run-audit.ps1`) |
| [`tool/`](tool/) | `flutter_rails_audit` read-only Dart audit tool built on `package:analyzer`, plus its unit/CLI tests |
| [`examples/`](examples/) | Executable regression fixture ([`examples/async_lifecycle/`](examples/async_lifecycle/)) |
| [`INSTALL.md`](INSTALL.md) | Universal installer flags, harness paths, `npx skills`, manual setup, update/uninstall |

## Validation

On **Flutter 3.50.0+** in debug widget tests, three callbacks in [the regression fixture](examples/async_lifecycle/test/set_state_callback_test.dart) trigger the framework's Future-result assertion. A synchronous update after awaited work and a separate asynchronous API named `setState` both succeed. [The runtime leak fixture](examples/async_lifecycle/test/controller_leak_test.dart) uses `leak_tracker_flutter_testing` to prove that a properly disposed `TextEditingController` passes leak-free while an undisposed one is caught at runtime (matching `flutter_rails_audit`'s static `undisposed-controller` lead).

Repeat from the repository root after resolving tool and example dependencies:

```sh
(cd examples/async_lifecycle && flutter test --no-pub)
dart run tool/bin/flutter_rails_audit.dart --root examples/async_lifecycle --path test/set_state_callback_test.dart --format json
```

<details>
<summary><strong>Recorded validation snapshot — 2026-11-14, Windows x64, Flutter 3.50 / Dart 3.14, analyzer 14.7.0</strong></summary>

- The lints in `templates/analysis_options.yaml` resolve with no unknown-rule warnings and each fires on a probe file that reproduces the old Rust scanner's rules. The fallback search patterns match the remaining cases on the same file with both ripgrep 15.2.0 and `git grep`.
- `flutter_rails_audit`: 68 unit/CLI tests pass (`dart test`), `dart analyze` is clean.
- On the Flutter framework (`packages/flutter`, 679 files, 527k lines, ~10 s including JIT startup): 0 syntax errors and 3 ownership leads, each worth a look. Two are app-lifetime `ValueNotifier`s in bindings and one is a fallback `ValueNotifier` created in `build()`. A false positive found in this run (a field controller reassigned in `build()` and disposed correctly) was fixed and covered by a test.
- On the Flutter Gallery app (`dev/integration_tests/flutter_gallery`, 102 files): source inspection identified 10 ownership leads involving controllers without a local `dispose` call or a `TextEditingController` constructed in `build()`. Establishing a leak would also require tracing ownership and showing that the resource outlives its intended lifetime.

</details>

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for Dart API/async contracts, Flutter lifecycle regressions, ownership counterexamples, version checks, and safe detector changes. [CI](.github/workflows/skill-ci.yml) includes the Dart tool and semantic tests plus the Flutter lifecycle example on Linux, macOS, and Windows with a pinned SDK. Configured coverage is not evidence of a completed hosted run.

## License

MIT. See [`LICENSE`](LICENSE).
