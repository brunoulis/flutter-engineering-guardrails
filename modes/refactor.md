# Refactor

Improve an identified issue while preserving observable behavior.

1. Classify the request first: **bug fix**, **behavior-preserving cleanup**, **API change**, or **migration**. Never disguise the latter two as cleanup.
2. Establish a *before* baseline and characterize risky untested behavior before editing.
3. Keep one structural theme per slice within the scope budget ([refactor-execution](../references/refactor-execution.md)); separate formatting, bug fixes, and structural moves. Avoid repo-wide auto-fixes, blanket lint suppressions, or unrequested dependency/routing rewrites.
4. Verify preserved contracts with affected tests and `sh "<skill-dir>/scripts/run-audit.sh" gate --root .`. When splitting a refactor across parallel workers, use isolated worktrees with `--write-scope` and `--no-update-baseline` and run one integrated final `gate` ([agent-workflow](../references/agent-workflow.md#topology-decision-matrix)). Record rollback notes, uncovered scope, and what was intentionally **not** refactored using [refactor-plan](../templates/refactor-plan.md).
