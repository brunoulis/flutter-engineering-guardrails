---
name: flutter-engineering-guardrails
description: >-
  Use when creating, reviewing or refactoring Dart libraries, packages, CLI tools,
  services or Flutter apps. Applies to Dart types, public APIs, Futures/Streams,
  resource ownership, isolates and dependency migrations, as well as Flutter
  widgets, state, navigation, lifecycle, layout and performance.
license: MIT
compatibility: Project-compatible Dart SDK for Dart checks; Flutter SDK only for Flutter packages. Bundled audit tool requires Dart >=3.13.0 <4.0.0 and its own dependency resolution. The tool's minimum SDK does not set the audited project's minimum. ripgrep recommended; git grep fallback.
metadata:
  version: "1.2.0"
  family: "engineering-guardrails"
---

# Dart and Flutter engineering guardrails

Work from the affected pubspec, callers and resolved SDK. Keep pure Dart independent of Flutter. Trace resource ownership through cancellation, errors and disposal. When listeners or writers can call back into a controller, publish consistent state before invoking them. Handle immediate success, synchronous throws and delayed completion; a finite chain of legal retries must finish without growing the stack.

Test the public contract across both immediate and deferred scheduling. To exercise a join, hold the first write open with a Completer and wait for the writer-start event before joining. A synchronous throw may already have finished when flush returns; a later call can legitimately be a new attempt. Await an observable event before inspecting calls.

Use the affected analyzer and tests; on memory-constrained machines, run heavy Dart/Flutter commands sequentially and launch the bundled auditor via `scripts/run-audit.sh` (or `scripts/run-audit.ps1`), which prefers the compiled AOT binary in `bin/`. For fast iteration use `--format agent` with `--changed` (or `--changed-base REF`), `--format pr` for compact GitHub PR comments, or `watch --root .` for incremental delta polling; for done-checks use `gate --root .` (also supports `--format pr`); read and record project rules via `rules --root .` (`dart/RULES.md`). Use `explain [rule]`, `doctor --root .`, and `init --root .` for rule playbooks, environment checks, and `.flutter-rails.yaml` generation, and `--format guardrails` for the shared family report schema. Read related source together; inspect summary output first and expand failing checks. For [lifecycle](references/async-lifecycle-and-errors.md) or [native bridges](references/native-bridge-contracts.md), read the relevant section. For audits, migrations, performance or wider refactors, select the matching workflow in the [engineering guide](engineering-guide.md). Keep audits read-only unless edits are requested. Confirm a defect with a reachable trigger, violated contract and failing outcome. For behavior supplied by callers or dependencies, cite an actual implementation, observed input or explicit guarantee. An imagined implementation alone is insufficient. Check the nearest valid case. Report what ran and any uncovered scope. A review can finish with zero confirmed defects.
