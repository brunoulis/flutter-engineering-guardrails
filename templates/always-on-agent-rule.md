# Minimal project instruction for AGENTS.md, CLAUDE.md or Hermes

Insert the following text into **the agent's/project's own configuration** if you want the rules to persist without repeating the prompt in every task. It is optional.

---

Classify the affected package first: Dart library/CLI/service or Flutter application. For pure Dart, use the language/API and async/I/O references and Dart tooling; UI-only checks are N/A. Preserve stdout/stderr/exit contracts where relevant. Check actual SDK/language/package versions and matching official documentation before library use, cleanup or updates. Do not install Flutter or migrate dependencies merely to match a template.

For any Flutter/Dart change or review, use the `flutter-engineering-guardrails` skill (and the matching specialist `flutter-*` / `dart-*` companion skill when relevant, such as `flutter-rust-and-ffi` for Rust/FFI bridges, `flutter-layout-and-previews`, `flutter-routing`, `flutter-localization`, `flutter-testing`, `flutter-data-and-networking`, `dart-modern-idioms`, or `dart-cli`). Load only the references relevant to the task. The source of truth is the code, the project's conventions and the `.flutter-rails.yaml` file (if present). **Simplicity first — flat by default, minimal hops:** start at Level 0 (local state or 1–2 flat colocated files per feature) and pass the Abstraction Budget Gate before adding any new layer, `abstract interface`, `UseCase`, `Repository`/`DataSource` wrapper, `Entity → DTO` double-mapper, DI container, or package; escalate only for 2+ real callers/implementations, shared async lifecycle, or a genuine UI-vs-I/O or native/FFI boundary. In layered repos, keep existing conventions and copy the simplest sibling. Test directly with `WidgetTester` and real contracts or thin I/O fakes instead of inventing seams just to mock. In the absence of evidence, do not introduce new architecture, state management, libraries or packages. Prioritize correctness, resource ownership and disposal, regression tests, responsive/accessible UI, and small reversible changes. Use `audit` for diagnosis without modifications; `implement` for features; `refactor` for cleanup with preserved behavior; `deep-refactor` for justified migrations. Do not claim that tests were run or that performance improved without evidence.

---

**Note:** this is not a substitute for CI or hooks. If the skill is not installed/available to the agent, the agent must state the limitation instead of pretending it applied it.
