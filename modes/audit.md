# Audit

Inspect the authorized scope and report evidence. Do not modify source files or lockfiles.

1. Classify each package as pure Dart (library/CLI/service) or Flutter from its `pubspec.yaml`, imports, and entry points; load UI/state references only for Flutter.
2. Run the auditor from the project root, `sh "<skill-dir>/scripts/run-audit.sh" --root . --format agent` (add `--changed` to review only the diff), plus the project's analyzer when relevant. Fall back to `rg`/`git grep` patterns in [refactor-audit](../references/refactor-audit.md) if the auditor cannot run.
3. For each finding give `file:line`, priority, status (**confirmed** / **probable** / **heuristic**), trigger/consequence, attribution (introduced/pre-existing/unknown), disposition, minimal fix, and validation. Keep legitimate code and note why.
4. Report uncovered scope and actual checks; a clean audit may recommend no changes. Use [audit-report](../templates/audit-report.md) for formal reports (0–3 initial actions). Across multi-package monorepos, optionally fan out one read-only subagent per package using [agent-workflow](../references/agent-workflow.md#worker-brief-contract) and verify every P0/P1 claim against the code yourself.
