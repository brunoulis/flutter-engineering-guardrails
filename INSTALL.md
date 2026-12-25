# Install Dart and Flutter Engineering Guardrails

Install only the language skills needed by the project. This repository distributes a portable **9-skill suite**: the core `flutter-engineering-guardrails` folder plus 8 self-contained specialist skills under `skills/` (native plugin manifests, lifecycle hooks and persistent mode switches are not supplied).

## Quick start: one-command universal install

No Node.js, npm, or full git history clone is required. By default, the installer installs all **9 skills** (core + 8 specialists), downloading only the runtime payload (excluding `.git/`, `assets/`, `examples/`, and `tool/test/`), storing **one canonical copy per skill** under `.agents/skills/<skill-name>/`, and creating lightweight symlinks (POSIX) or NTFS Directory Junctions (Windows, no administrator rights needed) for every detected harness. Each installed skill records its own `.install-manifest` so `--uninstall` removes only managed skills from this repository.

### macOS / Linux / WSL

```sh
curl -fsSL https://raw.githubusercontent.com/brunoulis/flutter-engineering-guardrails/main/install.sh | sh
```

With flags (note `-s --`):

```sh
# Install into the current project for specific harnesses
curl -fsSL https://raw.githubusercontent.com/brunoulis/flutter-engineering-guardrails/main/install.sh | sh -s -- --project . --agent claude-code,cursor

# Install only the core skill, or only specific companion skills (e.g. pure Dart + Rust bridge)
curl -fsSL https://raw.githubusercontent.com/brunoulis/flutter-engineering-guardrails/main/install.sh | sh -s -- --core-only
curl -fsSL https://raw.githubusercontent.com/brunoulis/flutter-engineering-guardrails/main/install.sh | sh -s -- --skill flutter-engineering-guardrails,dart-modern-idioms,dart-cli,flutter-rust-and-ffi

# Preview detected harnesses and RAM profile without writing
curl -fsSL https://raw.githubusercontent.com/brunoulis/flutter-engineering-guardrails/main/install.sh | sh -s -- --dry-run

# Also prepare tool/ dependencies (if Dart is installed and RAM >= 768 MB)
curl -fsSL https://raw.githubusercontent.com/brunoulis/flutter-engineering-guardrails/main/install.sh | sh -s -- --with-tool
```

### Windows (PowerShell 5.1+ / 7+)

```powershell
irm https://raw.githubusercontent.com/brunoulis/flutter-engineering-guardrails/main/install.ps1 | iex
```

With environment overrides (when piping to `iex`):

```powershell
$env:FLUTTER_RAILS_SCOPE="project"; $env:FLUTTER_RAILS_AGENTS="claude-code,cursor"; irm https://raw.githubusercontent.com/brunoulis/flutter-engineering-guardrails/main/install.ps1 | iex
```

Or run the script directly with parameters (`-Project . -Agent claude-code,cursor`, `-CoreOnly`, `-Skill dart-cli,flutter-rust-and-ffi`, `-ListSkills`, `-All`, `-Copy`, `-WithTool`, `-MaxMemoryMb 512`, `-DryRun`, `-ListAgents`, `-Uninstall`, `-Force`).

> **Note:** For reproducible installs, pin a reviewed tag or commit with `--ref <tag-or-sha>` (or `$env:FLUTTER_RAILS_REF`). Local improvements are not available remotely until pushed.

## Supported harnesses and directories

| Harness | `--agent` ID (aliases) | Personal directory (default) | Project directory (`--project`) |
|---|---|---|---|
| Universal standard (Codex, Antigravity) | `agents` (`codex`, `antigravity`) | `~/.agents/skills/flutter-engineering-guardrails/` | `.agents/skills/flutter-engineering-guardrails/` |
| Claude Code | `claude-code` (`claude`) | `~/.claude/skills/flutter-engineering-guardrails/` | `.claude/skills/flutter-engineering-guardrails/` |
| Cursor | `cursor` | `~/.cursor/skills/flutter-engineering-guardrails/` | `.cursor/skills/flutter-engineering-guardrails/` |
| Gemini CLI | `gemini-cli` (`gemini`) | `~/.gemini/skills/flutter-engineering-guardrails/` | `.gemini/skills/flutter-engineering-guardrails/` |
| OpenCode | `opencode` | `${XDG_CONFIG_HOME:-~/.config}/opencode/skills/flutter-engineering-guardrails/` | `.opencode/skills/flutter-engineering-guardrails/` |
| Windsurf | `windsurf` | `~/.codeium/windsurf/skills/flutter-engineering-guardrails/` | `.windsurf/skills/flutter-engineering-guardrails/` |
| GitHub Copilot | `copilot` (`github-copilot`) | `~/.copilot/skills/flutter-engineering-guardrails/` | `.github/skills/flutter-engineering-guardrails/` |
| Hermes Agent | `hermes` (`hermes-agent`) | `${HERMES_HOME:-~/.hermes}/skills/flutter-engineering-guardrails/` | `.hermes/skills/flutter-engineering-guardrails/` |
| Roo Code | `roo` (`roo-code`) | `~/.roo/skills/flutter-engineering-guardrails/` | `.roo/skills/flutter-engineering-guardrails/` |
| Cline | `cline` | `~/.cline/skills/flutter-engineering-guardrails/` | `.cline/skills/flutter-engineering-guardrails/` |

Project paths are relative to the **consuming project**, not this source repository. The installer records `.install-manifest` inside the canonical directory and refuses to overwrite an unmanaged existing directory unless `--force` (`-Force`) is passed.

### Installer options

| Flag (`install.sh` / `install.ps1`) | Purpose |
|---|---|
| `--global` / `-Global` | Install for the current user (default) |
| `--project [dir]` / `-Project <dir>` | Install into a project directory |
| `--agent <csv>` / `-Agent <csv>` | Target specific harnesses (repeatable) |
| `--all` / `-All` | Link/junction all supported harnesses |
| `--core-only` / `-CoreOnly` | Install/uninstall only the core `flutter-engineering-guardrails` skill |
| `--skill <csv>` / `-Skill <csv>` | Install/uninstall only the listed suite skill names (repeatable; mutually exclusive with `--core-only`) |
| `--list-skills` / `-ListSkills` | List the core and 8 companion skills included in the suite |
| `--copy` / `-Copy` | Copy files into each harness instead of symlinking/junctioning |
| `--with-tool` / `-WithTool` | Run `dart pub get --enforce-lockfile` in `tool/` and compile the native AOT binary into `bin/` (only when core is selected, Dart is present, and free RAM >= 768 MB; falls back to JIT `dart run` if compilation fails) |
| `--max-memory-mb <MB>` / `-MaxMemoryMb <MB>` | Override detected Dart VM heap budget (>= 64) |
| `--ref <ref>` / `-Ref <ref>` | Branch, tag, or commit to fetch (default: `main`) |
| `--source <dir>` / `-Source <dir>` | Install from a local directory (offline/CI) |
| `--dry-run` / `-DryRun` | Show RAM profile and planned actions without writing |
| `--list-agents` / `-ListAgents` | List harnesses, detection status and paths |
| `--uninstall` / `-Uninstall` | Remove only managed links/junctions and canonical dirs (all 9 by default, or the subset given by `--core-only`/`--skill`) |
| `--force` / `-Force` | Overwrite unmanaged existing dirs or bypass the `--with-tool` RAM guard |

Environment overrides for skill selection: `FLUTTER_RAILS_CORE_ONLY=1` or `FLUTTER_RAILS_SKILLS="dart-cli,flutter-rust-and-ffi"`.

## Memory-safe behavior (so the machine does not freeze)

Both installers and the bundled audit wrapper scripts (`scripts/run-audit.sh` and `scripts/run-audit.ps1`) inspect live system RAM (`MemAvailable` on Linux, `sysctl` + `vm_stat` on macOS, `Win32_OperatingSystem` on Windows) and choose a conservative profile:

| Profile | Condition | Dart VM heap cap | Default type resolution | Recommended `-j` |
|---|---|---|---|---|
| `low` | Free < 2048 MB **or** total <= 8192 MB | 256–512 MB | Off (`--no-resolve`) | 1 |
| `medium` | 2048–6143 MB free and total > 8192 MB | 512–1024 MB | On | 2 |
| `high` | Free >= 6144 MB and total > 8192 MB | 1024–2048 MB | On | 4 |

- **During install:** no build or test suite runs. Optional `--with-tool` skips `dart pub get` if free RAM < 768 MB (unless `--force`).
- **During audit:** run the wrapper instead of raw `dart run`:
  - POSIX: `<skill>/scripts/run-audit.sh --root <project> [options]`
  - Windows: `<skill>\scripts\run-audit.ps1 --root <project> [options]`
  - The wrapper prefers a fresh native AOT binary in `bin/` (no JIT startup cost), falls back to `--old_gen_heap_size` JIT execution, lowers CPU priority (`nice -n 10` on POSIX), refuses to start below 384 MB free RAM (exit `75`, pointing to `rg`/`git grep` fallbacks), keeps all notices on `stderr` so `--format json` / `--format sarif` / `--format agent` stdout stays valid, and passes `--max-memory-mb` (except for `rules`, `explain`, `doctor`, `init`, and `--help`) so `flutter_rails_audit` downgrades from resolved analysis to syntax-only if RSS crosses the soft budget.

## Alternative A: skills CLI

The [skills CLI 1.8.1](https://github.com/vercel-labs/skills/tree/v1.8.1) requires Node >=22.20.0. This optional installer dependency is separate from the language's own toolchain. From the consuming project, replace the quoted path with a clean checkout of this skill:

```sh
npx --yes skills@1.8.1 add "<absolute-path-to-clean-skill-folder>" --list
npx --yes skills@1.8.1 add "<absolute-path-to-clean-skill-folder>" --skill flutter-engineering-guardrails --agent codex --copy
npx --yes skills@1.8.1 add "<absolute-path-to-clean-skill-folder>" --skill flutter-rust-and-ffi --agent codex --copy
npx --yes skills@1.8.1 list --agent codex
```

Choose `--agent claude-code` or `--agent hermes-agent` for those hosts. Add `--global` only for an intentional personal installation. `--copy` avoids relying on symlink privileges. Do not use `--all` to install unrelated skills/agents.

A published, verified GitHub source can replace the local path, using `owner/repository@<reviewed-tag-or-full-commit>`.

## Alternative B: manual portable folder installation

Copy the clean core folder to `<skills-dir>/flutter-engineering-guardrails/` with `SKILL.md` directly inside it, and copy any desired sibling folders from `skills/<name>/` (each is self-contained) directly to `<skills-dir>/<name>/`. Do not copy only `SKILL.md` or nest the repository folder twice. This route needs no Node/npm and does not run the bundled tools. Do not ship `.git`, build outputs, caches, `node_modules`, credentials or external audit corpora.

## Confirm discovery and language scope

Refresh the host's skill list or start a new session if needed. Verify the installed file, exact skill name and relevant references. Then request:

> Use `flutter-engineering-guardrails`. Review this pure-Dart CLI in audit mode. Check its actual SDK and packages, JSON boundary, async shutdown and stdout/stderr/exit contracts. Do not introduce Flutter. For a Flutter app, also inspect relevant widget/state/lifecycle contracts.

Scope: Dart libraries, packages, CLI tools and services, plus Flutter applications. A Dart-only project does not need Flutter, widgets, state frameworks or `flutter_lints`. The historical skill ID is retained for compatibility.

A successful file copy or CLI listing proves placement, not that a running host loaded or followed the instructions. Check the host's skill picker/explicit invocation and inspect its response. Resolve duplicate copies with the same name if the wrong revision loads; do not assume hosts merge them.

## Optional tool preparation

The instructions need no SDK. The optional Dart auditor requires Dart >=3.13.0 <4.0.0 and its locked dependencies. Running `scripts/run-audit.sh` (or `run-audit.ps1`) prepares `tool/` lazily on first run with a capped Dart heap. To prepare it manually:

```sh
cd tool
dart pub get --enforce-lockfile
dart analyze
dart test
```

A standalone Dart SDK is sufficient for this tool. Flutter is needed only for Flutter project checks and `examples/async_lifecycle`; do not install it for a pure-Dart target.

## Optional project routing and maintenance

If persistent project guidance is wanted, merge the language-scoped paragraph from [the routing template](templates/always-on-agent-rule.md) into the existing `AGENTS.md`/`CLAUDE.md` or supported host configuration. Preserve existing instructions.

- **Update:** re-run the same one-command installer (it refreshes only managed files under the canonical directory and preserves symlinks/junctions). Review diff/ref changes first if pinning versions.
- **Uninstall:** run `install.sh --uninstall` (or `install.ps1 -Uninstall`), adding `--project <dir>` for a project installation. Only managed links/junctions and the canonical directory are removed; sibling skills and project files remain untouched.

## Optional subagent templates

For hosts that support custom subagents, [templates/subagents/](templates/subagents/README.md) provides three opt-in role definitions (`flutter-auditor`, `flutter-implementer`, `flutter-reviewer`) paired with [references/subagents.md](references/subagents.md). In Claude Code, copy the desired files into `.claude/agents/` (project) or `~/.claude/agents/` (personal); on Antigravity, Codex, or Cursor, paste the role body with the 6-field brief. Installing the skill never writes to `.claude/agents/` automatically.

## Basis and verification limits

The distribution pattern is informed by [Ponytail installation](https://github.com/DietrichGebert/ponytail/blob/main/INSTALL.md) and [agent portability](https://github.com/DietrichGebert/ponytail/blob/main/docs/agent-portability.md): shared skill content with host-specific installation. Ponytail's plugin commands require its adapters; they are not commands for this repository.

Core paths checked against official [Codex](https://learn.chatgpt.com/docs/build-skills), [Claude Code](https://code.claude.com/docs/en/skills), [Hermes](https://hermes-agent.nousresearch.com/docs/user-guide/features/skills/) and [skills 1.8.1](https://github.com/vercel-labs/skills/blob/v1.8.1/docs/commands.md) documentation. Host discovery and OS support must be reported separately from an installer smoke test.
