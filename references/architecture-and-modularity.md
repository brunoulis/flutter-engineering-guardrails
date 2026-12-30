# Adaptive architecture: structure by need, not by fashion

The official Flutter guide describes UI (views/ViewModels) and data (repositories/services) as a **recommended but adaptable** architecture, with an optional domain layer. See https://docs.flutter.dev/app-architecture/guide.

## Progressive Structure Ladder

Start at the **lowest level** that keeps behavior clear, testable, and safe. A reader should understand a feature flow **top-to-bottom in under 30 seconds** without bouncing across 5 forwarding files. Move up a level only when concrete reuse, shared lifecycle, or multiple real implementations require it — never by habit or LOC count.

### Level 0 (Default) — Small feature, screen, or pure-Dart module (1 flat colocated file)
```text
lib/
  features/
    tasks_screen.dart   # screen, local state/notifier, and small feature types together
```
Keep code that changes together in the same file. Plain Dart functions and local state (`StatefulWidget` or a colocated notifier) beat premature `UseCase` / `Repository` / `DataSource` / `Mapper` trees. Keep direct HTTP/storage I/O out of `build()` (pass an injected client/service or trigger it from lifecycle/controller code).

### Level 1 — Medium feature with real reuse or async lifecycle (2–3 flat files)
```text
lib/
  features/
    orders/
      orders_screen.dart      # UI rendering and user events only
      orders_controller.dart  # ViewModel / notifier with cancellation, loading/error state
      orders_service.dart     # HTTP/storage boundary shared by 2+ callers or non-trivial parsing
```
Split into 2–3 flat files **only** when state/service logic has **2+ callers**, owns non-trivial async/cancellation/disposal lifecycles, or needs independent pure-Dart unit testing. Do not invent empty `usecases/`, `interfaces/`, `mappers/`, or `constants/` subfolders for tiny 5–15 line declarations.

### Level 2 — Large feature or genuine polymorphic/platform boundary
Introduce an `abstract interface class` port, separate adapter file, or internal package **only** when at least one of these holds:
- There are **2+ real runtime implementations** (for example, remote API + offline cache, or real payment SDK + deterministic test fake at an external network edge).
- There is a **distinct platform, native/FFI, or trust boundary** (`MethodChannel`, `Pigeon`, `flutter_rust_bridge`, `dart:ffi`, web vs desktop/mobile implementations).
- Direct `WidgetTester` / unit tests cannot stay reliable without a real seam at the I/O boundary.

**Existing layered repositories:** keep the repository's conventions during local edits — do not reorganize working code just to match a ladder. Copy the **simplest sibling** feature as your model, not the most elaborate one. Give each controller/ViewModel action one consistent shape: validate input (one guard, one clear field reason — avoid 5+ checks joined with `||` behind one generic message) → one service/repository call → single error-mapping path (no multiple `try/catch` blocks or copied `on DioException`/`on FormatException` ladders per method).

## Abstraction Budget Gate

Before creating a new file, `abstract interface`, `UseCase`, `Repository`, wrapper class, factory, or helper function, answer:
1. Is there a **second real caller or runtime implementation** right now?
2. Does it remove real coupling or isolate a genuine boundary (UI vs I/O, native/FFI, external network, shared lifecycle)?
3. Could inline or colocated code read cleanly top-to-bottom in under 30 seconds?
4. How many extra file jumps does a reader now have to trace?

If the answers favor keeping it flat and local, **do not extract**. Re-evaluate only when concrete pain appears. Do not build DI containers or `Repository`/`UseCase` seams solely to mock in tests when `WidgetTester` + constructor injection at the I/O edge works directly.

## First: does it really need a new abstraction?

| Observed symptom | Candidate minimal solution | Escalate to another layer only if... |
|---|---|---|
| Simple local calculation | Pure method or Dart helper | It repeats significantly or requires complex independent tests |
| Single-view form | Local state / existing ViewModel | There are shared rules, complex cancellation/validation or cross-screen state |
| One-off HTTP call | Existing client/service + model if it is a boundary | There is caching, multiple sources, reconciliation or domain contracts |
| Data read by several screens | Existing repository or notifier | There is loading state, caching, permissions or cross-feature consistency |
| New self-contained feature | Feature folder with UI and logic | There are stable dependencies and APIs that justify an internal package |
| Files too large | Extract by responsibility and testability | Length alone is **not** enough for new packages |

## Adaptive decision matrix

1. **Keep as is** if the code is small, understandable, testable and rarely changes. Do not demand OOP where a pure function is better.
2. **Extract method/helper** if it reduces branching, improves naming or avoids real duplication.
3. **Extract widget** if it delimits a visual responsibility, state/rebuild or semantic reuse. Prefer clear components over a cascade of builder functions that hide dependencies.
4. **Separate ViewModel / service / repository** when a boundary brings testability, side-effect management, caching, typing or a well-defined responsibility. Do not create all three layers for every endpoint.
5. **Extract feature/package/workspace** only when internal cohesion is high, dependencies between modules are controlled, there is independent reuse/ownership, or a publishing/build boundary adds measurable value.

An example structure (NOT mandatory):

```text
lib/
  app/                        # composition root, routing, theme
  features/
    orders/
      presentation/           # existing views/widgets/viewmodels
      data/                   # repos/services only if they add value
      models/                 # contracts, invariants
  shared/                     # little, only proven reuse
```

## State and dependency

- **Ownership:** Who instantiates the state, who listens to it, when is it destroyed?
- **Scope:** local state vs. feature/flow vs. global session. Do not lift everything into a singleton.
- **Direction:** UI may depend on data contracts; services should not couple to `BuildContext`, routes or widgets for convenience.
- **Injection:** constructor or existing Provider, enough to substitute dependencies in tests. Do not demand an external DI container if it adds no value.
- **Immutability:** preserve snapshots and avoid hidden mutations that do not notify.
- **Routes:** keep one main system; a mix can be valid as a documented transition, but do not introduce a third library.

## Package separation criteria

Evaluate first: real number of consumers, API stability, lifecycle/versioning, Flutter dependencies, build times, import/CI complexity and circular coupling. Do **not** create packages to gain the appearance of Clean Architecture.

**Anti-hybrid rule:** if a state/routing pattern is being migrated, define the per-feature order, adapters and removal of the old layer. Do not leave perpetual mixes without an owner.

## Small decision record

```text
Decision: keep Provider + ViewModel for this feature.
Evidence: it appears in neighboring screens and there are tests with that interface.
Alternatives: local setState, Riverpod, BLoC.
Why: shared state in this flow; migrating a framework does not reduce the task's risk.
Cost: one ChangeNotifier and its test; we do not add an extra use-case/repo.
Revisit if: coupling makes testing harder or duplicated logic reappears.
```

## Responsibility and platform boundaries

Separate native/platform integration, shared logic, and Flutter UI, as large multi-platform apps (e.g. RustDesk: native core, Flutter UI, per-platform glue) do. Turn the split into dependency rules the project can check:

- Shared/domain code does not import `package:flutter/*`, `dart:ui`, `dart:html`/`dart:js_interop`, or platform-specific files.
- Platform code (method/FFI channels, per-OS implementations) is reached through one interface; UI never calls the channel directly.
- Feature A does not import feature B's internals; go through a public entry point.

Check with the audit tool's import-graph rules (`import-cycle`, `high-fan-out`) and `rg "^import 'package:flutter"` over the shared layer. Define the layers first from the existing project layout; do not impose new folders to satisfy the rule.
