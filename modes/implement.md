# Implement

Deliver the smallest complete change matching the project's existing conventions and contracts.

1. Verify the actual resolved SDK and package versions (`pubspec.lock`, `.dart_tool/package_config.json`) before changing library-dependent code (R0a in [engineering-guide.md](../engineering-guide.md)). Keep pure Dart free of Flutter dependencies.
2. Trace resource ownership (controllers, streams, timers, futures, caches) through cancellation, errors, and disposal. Publish consistent state before invoking callbacks/listeners.
3. Add focused tests covering both immediate and deferred scheduling (use a `Completer` and start-event barrier for joins), plus error paths.
4. Run `sh "<skill-dir>/scripts/run-audit.sh" gate --root .` (or the affected `dart`/`flutter` formatter, analyzer, and tests sequentially on tight RAM). `gate` lists `info` notices without failing on them (`flutter analyze` on its own does fail): report those that predate your change as pre-existing and leave that code alone. For public API, lifecycle, isolate, or native-bridge changes, run a clean-context [adversarial review](../references/agent-workflow.md#independent-review-prompt). Report commands actually run and include the [Regression Surface Report](../references/refactor-execution.md#regression-surface-report-required-output-for-implement-and-refactor) (compact for trivial tasks).
