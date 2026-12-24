# Subagent roles, isolation and lifecycle

Use this reference when dispatching subagents under [agent-workflow](agent-workflow.md). Stay single-agent for focused single-package edits. Ready-to-copy opt-in definitions live in [templates/subagents/](../templates/subagents/README.md).

## Role catalog

Every subagent starts with a clean or narrow context and loads only the minimum skill files for its role.

| Role | Access | Minimum skill files to read | Allowed work & checks | Required return shape |
| --- | --- | --- | --- | --- |
| `flutter-auditor` | Read-only | `SKILL.md`, `modes/audit.md`, `dart/RULES.md` | Classify pure Dart vs. Flutter from `pubspec.yaml`; run `run-audit.sh --root . --format agent` (and `dart`/`flutter analyze` when authorized); never edit or write `.flutter-guardrails/` | Summary + findings table (`file:line`, priority P0–P3, status confirmed/probable/heuristic, trigger, smallest fix) + uncovered scope |
| `flutter-implementer` | Write (isolated worktree) | `SKILL.md`, active mode (`modes/implement.md` or `modes/refactor.md`), `dart/RULES.md`, **at most 1** domain reference named in the brief | Edit only inside `--write-scope`; keep pure Dart free of Flutter deps; trace resource disposal and scheduling; run `gate` with repeatable `--write-scope` + `--base` + `--no-update-baseline` | 5-line deliverable (`Scope`, `Change`, `Checks`, `Perf`, `Risks`) + `file:line` evidence, **or** `BLOCKED` |
| `flutter-reviewer` | Read-only (fresh context) | `SKILL.md`, `dart/RULES.md` | Inspect only base rev, diff, affected call paths, contract/oracle, and check outputs; hunt lifecycle leaks, scheduling bugs, and layout/bridge drift | Verdict (`GO \| GO WITH RISKS \| NO-GO`) + attributed findings table (`introduced / pre-existing / unknown`) + checks reviewed |

## Information boundary (parent ↔ subagent)

Control what crosses the boundary so workers stay lean and reviewers stay unanchored.

| Direction | Must pass | Must NOT pass |
| --- | --- | --- |
| Coordinator → `flutter-auditor` | Package path(s), pure Dart vs. Flutter classification (or ask to detect), `dart/RULES.md`, concrete audit questions | Leading hypotheses, full session transcript |
| Coordinator → `flutter-implementer` | Exact 6-field brief from [worker brief contract](agent-workflow.md#worker-brief-contract) + at most 1 domain reference path | Sibling workers' unrelated diffs, files outside scope, raw `--format json`/`sarif`/`guardrails` dumps |
| Coordinator → `flutter-reviewer` | Base SHA/ref, `git diff`, oracle/contract, and actual commands/results run | Implementer rationale, excuses, or "looks good" conclusions |
| Subagent → Coordinator | 5-line deliverable, structured findings table, or 4-line `BLOCKED` packet with exact `file:line` citations | Raw JSON/SARIF tool dumps, step-by-step narration |

## Lifecycle: `BLOCKED` escalation and resume vs. respawn

### When to stop and return `BLOCKED`

A `flutter-implementer` MUST stop and return `BLOCKED` instead of improvising when:

- The fix requires editing `pubspec.yaml`, `pubspec.lock`, shared models/routes, `build_runner` inputs, platform folders, or any file outside its `--write-scope`.
- A pre-existing failing test or analyzer error outside its scope prevents a clean pass.
- A required Dart/Flutter SDK tool is missing, or `gate` prints `stalled:`.

Never self-widen `--write-scope`, add blanket `// ignore_for_file`, skip tests, weaken `expect` matchers, or touch `.flutter-guardrails/gate-baseline.json` to force a green run. Return this exact 4-line packet:

```text
Status:   BLOCKED
Need:     <exact file, shared contract, or precondition outside write-scope>
Evidence: <file:line or exact command + failing line>
Options:  <1-2 concrete choices for the coordinator; zero out-of-scope edits made>
```

### Resume vs. respawn

| Situation | Action | Why |
| --- | --- | --- |
| Implementer missed a disposal check, deferred-scheduling test, or lint inside its own slice | **Resume the same `flutter-implementer`** | Reuses already-loaded package context with lower token cost |
| Transitioning from implementation to adversarial review | **Always spawn a fresh `flutter-reviewer`** | Prevents confirmation bias; never ask an implementer to review itself |
| Worker went down a dead-end approach or hit churn (extra flags/timers/layers) | **Spawn a fresh `flutter-implementer`** against a clean worktree | Clears anchored assumptions and workaround layers |

## Harness adapter map

| Harness | How to wire the 3 roles |
| --- | --- |
| **Claude Code** | Copy `flutter-*.md` from [templates/subagents/](../templates/subagents/README.md) into `.claude/agents/` (project) or `~/.claude/agents/` (personal). `flutter-implementer` uses `isolation: worktree`; `flutter-auditor` and `flutter-reviewer` disallow `Write`, `Edit`, and `NotebookEdit` while omitting `tools:` so Dart/Flutter MCP and LSP tools are inherited. Pass the resolved `<skill-dir>` path in the brief's `Base & Rules:` or `Verify:` line. |
| **Antigravity** | Use `invoke_subagent` with `TypeName: "research"` for read-only `flutter-auditor` and `flutter-reviewer` (paste the role checklist + brief); use `define_subagent` (or `self`) with `Workspace: "share"` or `"branch"` for parallel `flutter-implementer` workers. |
| **Codex / Cursor / other harnesses** | Paste the body of the matching template in `templates/subagents/` plus the 6-field brief into the subagent task prompt. Use a read-only sandbox for `auditor`/`reviewer` and an isolated Git worktree for parallel `implementer` runs. |

## Dart / Flutter-specific subagent guardrails

- **Monorepo package fan-out:** assign one read-only `flutter-auditor` per package; the coordinator verifies every P0/P1 finding against code before reporting.
- **No concurrent toolchain mutation:** never run concurrent `dart pub get`, `flutter pub get`, `build_runner`, Gradle, or Xcode builds in the same working directory (`.dart_tool/` and native caches contend).
- **Concurrency budget:** run independent checks in parallel when the launcher recommends `-j 2` or more; serialize them at `-j 1` (and pass `--low-memory` when needed).
- **Baseline & live app ownership:** only the coordinator updates `.flutter-guardrails/gate-baseline.json` (workers always pass `--no-update-baseline`), and only the coordinator hot-reloads or inspects the running Flutter app / simulator after merging slices.
