# UI consistency with the app's existing design

Load when adding or changing a screen, dialog or component, and after any migration that could alter visuals (see [stateless migration](stateless-migration-and-ui-consistency.md) for state).

## Match siblings, not Flutter defaults

- Before writing UI, find a sibling screen or component that does the same job and copy its structure, sizes, colors and typography. Use the project's tokens (`AppColors`, theme text styles), not new literals.
- A default widget often looks out of place. Example in this app: compact tab bars use `SizedBox(height: 28)` with a green indicator (`AppColors.green.shade400`), `AppColors.textColor(context)` for the selected label, `AppColors.grey.shade500` for unselected and `fontSize: 13`; a bare `TabBar` (48 px) is visibly too tall.
- When a screen diverges from the rest (admin tabs were too tall), fix it with the same component settings used elsewhere; if the same block is repeated in 3+ places, say so and propose a shared widget instead of a fourth copy.

## Preserve UX through refactors

A refactor keeps animations, gestures, focus behavior and visual density.

- Never disable swipe or animations to simplify state (`NeverScrollableScrollPhysics` on a `TabBarView` removed an existing behavior).
- Keep `AnimatedSwitcher`/`FadeTransition`/Lottie loaders and their keys.
- Grep the diff for added or removed `physics`, `Animated*`, `*Transition`, `Duration`, `Curve`, `Lottie` and confirm each is intentional.
- To verify an animation, pump mid-transition (`pump(Duration(milliseconds: 100))`) and read opacities/positions, on the base commit and on the new one. A widget test does not measure the tab indicator slide or real frame timing; say what was not checked.

## Real Flutter mocks and cleanup

- **Real Flutter, rendered or open and ready:** build planning/approval mocks of Flutter screens or components as runnable Flutter widgets using the app's real theme/tokens (`AppColors`, text styles, layout primitives) and sibling patterns with in-memory fake data or stubbed callbacks. Present the real result yourself without asking the user to run `flutter run`: by default, capture real rendered screenshots from the Flutter mock (e.g. light/dark and narrow width) and share them in chat or embed them in the plan Markdown; launch/open a live clickable preview only when the user or a project rule explicitly requests an interactive mock to validate live behavior (gestures, animations, navigation). Never substitute HTML/CSS/SVG/web mockups or dump snippets for the user to run.
- **Respect language boundaries:** do not mock a non-Flutter program, pure-Dart CLI/library, or component owned by another language (for example, a native Rust overlay/window in a Flutter+Rust app) in Flutter; match the language and renderer that owns the mocked surface. For a hybrid feature spanning multiple stacks (e.g., Flutter + Rust), mock each surface in its owning stack (Flutter parts in Flutter, Rust parts in Rust) and clean up temporary mock code on every touched side.
- **Isolate, stop, and delete throwaway code yourself:** keep temporary mock widgets, preview routes/flags, fake fixtures, and temporary capture artifacts in the repo isolated so they unwind cleanly; avoid unapproved `pubspec.yaml` dependency additions and never update `.flutter-guardrails/gate-baseline.json` from temporary mock code (`--no-update-baseline`). Once approved and replaced (or rejected), stop any running preview process and delete all temporary mock scaffolding and capture files yourself (do not hand manual cleanup commands to the user) unless the user explicitly asks to retain them (e.g. as a permanent preview or test fixture), and confirm with `git status`/`git diff` that none remains.

## Check

Open the screen in light and dark themes and at narrow widths when possible; report honestly if the app was not run.
