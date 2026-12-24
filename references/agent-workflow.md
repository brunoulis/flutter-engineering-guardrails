# Agent orchestration, review, token efficiency and handoff

## Topology decision matrix

Choose the smallest topology that matches the risk and independence of the work. Multi-agent coordination pays for itself only when parallelism or clean-context independence outweighs token and merge overhead.

| Situation | Topology | Why |
| --- | --- | --- |
| Focused edit (1 package, 1 root cause, low risk) | **Single agent (linear)** | Fastest path; zero coordination or merge cost |
| Multi-package monorepo audit or independent checks | **Read-only fan-out** (1 subagent per package) | Safe parallelism with no `.dart_tool/` or file contention |
| Shared contract, public API, routing, or state-model change | **Sequential pipeline** (Design → Implement → Independent Review) | Prevents parallel workers from inventing conflicting models or routes |
| 2+ independent failure classes or disjoint feature/package slices | **Parallel writers in isolated worktrees** (`--write-scope` + `--no-update-baseline`) | Enforces write boundaries and avoids baseline merge conflicts |
| Public API, lifecycle/dispose, isolates, native bridges, deep refactor, or release | **Implementer + clean-context adversarial reviewer** | Eliminates confirmation bias before handoff |

## Work partitioning and suggested roles

- **Coordinator**: owns the plan, freezes shared models/`pubspec.yaml`/routing contracts on the base branch before fanning out writers, verifies delegated P0/P1 audit findings against code, owns live simulator/device UI verification, merges slices in order, and runs the single integrated `gate`.
- **Architect**: compares alternatives (including doing nothing / incremental slicing) and records the decision in [refactor-plan](../templates/refactor-plan.md) when architecture or migration is requested.
- **Implementer**: makes the smallest complete change within its declared write scope, traces resource ownership through cancellation/errors/disposal, and adds focused tests for immediate and deferred scheduling.
- **Adversarial Reviewer**: runs in a fresh context separate from the implementer; checks reachable triggers, lifecycle leaks, contract drift, and over-abstraction.

Partition rules:

- Split multi-failure work by **kind of failure** or **disjoint package/feature boundary**—never assign two writers to the same root cause, `pubspec.yaml`/`pubspec.lock`, shared route table, or `build_runner` input graph.
- Freeze shared public types, contracts, or dependency updates on the base commit first; only then spawn parallel writers against that base.
- Read `sh "<skill-dir>/scripts/run-audit.sh" rules --root .` (`dart/RULES.md`) before delegating so every worker follows project-specific rules from turn one.
- Respect the host's concurrency guidance: run independent checks in parallel when the launcher recommends `-j 2` or more, and strictly sequentially at `-j 1`.

## Worker brief contract

Give every delegated subagent the same six ordered fields (see [subagents](subagents.md) for role kits, `BLOCKED` escalation, resume-vs-respawn rules, and opt-in [templates/subagents/](../templates/subagents/README.md)) so workers stay inside scope and return compact, verifiable results:

```text
Mode:         <audit|implement|refactor> (<pure Dart|Flutter>)
Objective:    <1-2 sentences: observable outcome and what defines correctness>
Write scope:  READ-ONLY | <exact globs, e.g. lib/features/cart/** and test/features/cart/**>
Base & Rules: <base commit SHA/ref>; relevant dart/RULES.md items; what NOT to touch
Verify:       <exact command; writers pass repeatable --write-scope <glob> flags (e.g. sh "<skill-dir>/scripts/run-audit.sh" gate --root . --write-scope lib/features/cart/** --write-scope test/features/cart/** --base <ref> --no-update-baseline)>
Return:       five-line deliverable (Scope, Change, Checks, Perf, Risks) + exact file:line evidence
```

- Read-only workers edit nothing and leave no scratch files in the repository.
- Writer workers run `gate` with `--write-scope` and `--no-update-baseline` so parallel branches never conflict on `.flutter-guardrails/gate-baseline.json`.
- Workers never paste raw `--format json`, `sarif`, or `guardrails` dumps into their reply to the coordinator.

## Coordinator integration and stall protocol

1. **Verify delegated leads**: after a read-only multi-package audit, inspect the actual code for every P0/P1 finding before reporting or acting on it.
2. **Integrate in dependency order**: land shared models/contracts first, then merge independent worker branches one by one, checking for cross-feature drift (duplicate widgets/helpers, mismatched error types, accidental Flutter imports in pure Dart packages).
3. **Run one integrated `gate`**: once all slices are merged into the coordinator's working tree, run `sh "<skill-dir>/scripts/run-audit.sh" gate --root .` **without** `--no-update-baseline` so formatting, analysis, full tests, and the single `.flutter-guardrails/gate-baseline.json` ratchet update happen cleanly.
4. **Verify live UI once (when applicable)**: for Flutter UI changes with a running app reachable, the coordinator performs hot reload, inspects runtime errors, and verifies the rendered UI after integration.
5. **Stop on `stalled:`**: if `gate` prints `stalled:` (3 consecutive changes without lowering failing items), stop spawning retry loops and present the failing checks and options to the user.

## Use what the host offers

Use a row only when the host provides that tool; the skill works without any of them.

| Tool | Use it for |
| --- | --- |
| Dart / Flutter MCP or LSP | Symbol lookup, references, call sites, and reading resolved package source instead of guessing APIs. |
| Running Flutter app (MCP / hot reload) | Reloading integrated UI changes, reading runtime errors, and inspecting visual layout before claiming done. Owned by the coordinator, not parallel workers. |
| Background commands | Long `flutter test` or `gate` runs. Do not edit Dart files while the check runs, since its result covers the source it started from. |
| Subagents | Multi-package read-only audit fan-out, disjoint worktree writers, or clean-context adversarial review. Use the role kits and `BLOCKED`/resume lifecycle in [subagents](subagents.md) (or opt-in [templates/subagents/](../templates/subagents/README.md)); pass the 6-field brief, and for review pass base rev, diff, and oracle—not your conclusions. |
| Isolated worktrees | Two or more agents writing at the same time. Pass `--no-update-baseline` inside workers and serialize heavy native/Flutter builds on tight RAM (`-j 1`). |

## Context capsule and compaction recovery

During long or multi-agent sessions, maintain a compact 5-line state capsule in your working notes (updated when workers start, merge, or finish):

```text
Goal/Oracle:  <observable outcome + what defines done>
Base rev:     <SHA/ref>
Workers:      <name -> worktree/branch -> write-scope -> status>
Decisions:    <closed design choices + rules added to dart/RULES.md>
Next gate:    <pending verification, UI check, or merge step>
```

After context compaction, reread `SKILL.md`, `rules --root .`, and the state capsule before the next edit or worker dispatch.

## Independent review prompt

Pass only the base revision, the diff, the contract/oracle, and the actual checks run—omit the implementer's rationale or conclusions.

```text
You are an adversarial Dart/Flutter reviewer, independent of the implementation agent.
Inspect the diff and affected call paths. Search for undisposed controllers, streams,
timers, subscriptions, or listeners; state mutated after callbacks/notifications;
broken immediate vs deferred scheduling or sync-throw handling; Flutter dependencies
leaking into pure Dart packages; unbounded work/retries; layout/constraint/overflow
or kIsWeb breakpoint bugs; native bridge/platform-channel contract drift; speculative
abstraction layers; and missing regression tests. For every concern give:
file:line, reachable trigger, violated contract, impact, evidence, priority (P0-P3),
attribution (introduced / pre-existing / unknown), disposition, and smallest concrete fix.
Distinguish confirmed defects from hypotheses.
Return GO / GO WITH RISKS / NO-GO and the exact checks that ran.
```

## Reviewer feedback handling

Triage findings by evidence, not volume (see [triage rules](code-review-and-quality-score.md#triage-of-findings-from-another-agent-or-reviewer)). Resolve P0/P1 defects first, add regression tests, and keep pre-existing debt separate from introduced regressions. If successive review fixes add flags, caches, timers, or layers, run [churn control](refactor-execution.md#churn-control-stop-the-fix-spiral) before keeping them. Record stable, generalizable project rules (not one-off incident logs) with `sh "<skill-dir>/scripts/run-audit.sh" rules --root . --add "<rule>"` (`dart/RULES.md`).

## Dart / Flutter filesystem and build hygiene in multi-agent workflows

- Never run concurrent `dart pub get`, `flutter pub get`, `dart run build_runner`, Gradle, or Xcode builds inside the same working directory; `.dart_tool/` and native build caches contend or corrupt.
- Keep `.flutter-guardrails/gate-baseline.json` owned by the coordinator: parallel worktree workers pass `--no-update-baseline` so baseline ratchets never collide on merge.
- Do **not** run `flutter clean` or delete `.dart_tool/`/`build/` as a casual workaround; ask permission before disruptive cleanup.
- On tight RAM/disk (`-j 1`), run `gate` and `flutter test` sequentially and pass `--low-memory` when needed.

## Standard deliverable

Default handoff for focused changes is five lines:

```text
Scope:   <mode>: what changed and why; files touched
Change:  behavior added or preserved; contracts touched, or "none"
Checks:  each command or `gate` check: PASS | FAIL | UNVERIFIED (reason) | N/A (reason)
Perf:    measured before -> after on <workload>, or UNMEASURED
Risks:   open risks, unverified paths, rollback; or "none known"
```

Quote failing `gate` lines directly instead of retelling them. For `implement` and `refactor` changes affecting public APIs, lifecycle, routes, native bridges, or multiple components, include the [Regression Surface Report](refactor-execution.md#regression-surface-report-required-output-for-implement-and-refactor); for `deep-refactor`, record alternatives and migration gates in [refactor-plan](../templates/refactor-plan.md).
