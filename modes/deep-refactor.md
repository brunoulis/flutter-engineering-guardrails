# Deep refactor

Use only for explicitly requested architecture work or concrete evidence that a smaller change cannot solve the problem—never because a file is long or style feels imperfect.

1. Compare at least two viable options, including **do nothing / incremental slicing**, across effort, regression surface, testability, integration complexity, deadline, and rollback.
2. Define migration milestones, compatibility gates, and fallback paths before editing; prefer feature-by-feature migration in a running app over a speculative rewrite.
3. Stay in plan-only mode unless the user explicitly tasks implementation of specific slices. Follow [deep-refactor-and-migration](../references/deep-refactor-and-migration.md), and coordinate multi-slice merges and clean-context review via [agent-workflow](../references/agent-workflow.md#coordinator-integration-and-stall-protocol).
