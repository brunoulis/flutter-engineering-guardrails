#!/bin/sh
set -eu

# Universal one-command, memory-safe installer for flutter-engineering-guardrails.
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/brunoulis/flutter-engineering-guardrails/main/install.sh | sh
#   curl -fsSL ... | sh -s -- --project . --agent claude-code,cursor
#
# Never reads interactively from stdin (safe for `curl ... | sh`).

SKILL_NAME="flutter-engineering-guardrails"
REPO_OWNER="brunoulis"
REPO_NAME="flutter-engineering-guardrails"
DEFAULT_REF="main"
MIN_TOOL_AVAIL_MB=768
MANIFEST_NAME=".install-manifest"

# Defaults (overrideable via env vars or CLI flags)
scope="${FLUTTER_RAILS_SCOPE:-global}"
project_dir="${FLUTTER_RAILS_PROJECT:-.}"
requested_agents="${FLUTTER_RAILS_AGENTS:-}"
install_all="${FLUTTER_RAILS_ALL:-0}"
use_copy="${FLUTTER_RAILS_COPY:-0}"
with_tool="${FLUTTER_RAILS_WITH_TOOL:-0}"
ref="${FLUTTER_RAILS_REF:-$DEFAULT_REF}"
source_dir="${FLUTTER_RAILS_SOURCE:-}"
max_mem_override="${FLUTTER_RAILS_MAX_MEM_MB:-}"
force="${FLUTTER_RAILS_FORCE:-0}"
dry_run=0
list_agents=0
uninstall=0

tmp_root=""

cleanup() {
  if [ -n "$tmp_root" ] && [ -d "$tmp_root" ]; then
    rm -rf "$tmp_root"
  fi
}
trap cleanup EXIT INT TERM HUP

usage() {
  cat <<'EOF'
Install flutter-engineering-guardrails (universal, zero-Node, memory-safe).

Usage:
  install.sh [options]

Options:
  --global                Install for the current user (default)
  --project [dir]         Install into a project directory (default: .)
  --agent <list>          Comma-separated agents (repeatable).
                          Aliases: codex/antigravity -> agents, hermes-agent -> hermes
  --all                   Install links for all supported harnesses
  --copy                  Copy files into each harness instead of symlinking
  --with-tool             Run `dart pub get --enforce-lockfile` in tool/ if safe
  --max-memory-mb <MB>    Override detected Dart VM heap budget (>= 64)
  --ref <git-ref>         Branch, tag, or commit to download (default: main)
  --source <dir>          Install from a local directory instead of downloading
  --dry-run               Print planned actions and detected RAM without writing
  --list-agents           Show supported harnesses and target paths
  --uninstall             Remove managed installation and symlinks only
  --force                 Overwrite an unmanaged existing skill directory, or
                          bypass the --with-tool low-RAM guard
  -h, --help              Show this help

Environment overrides:
  FLUTTER_RAILS_SCOPE (global|project), FLUTTER_RAILS_PROJECT,
  FLUTTER_RAILS_AGENTS, FLUTTER_RAILS_ALL, FLUTTER_RAILS_COPY,
  FLUTTER_RAILS_WITH_TOOL, FLUTTER_RAILS_REF, FLUTTER_RAILS_SOURCE,
  FLUTTER_RAILS_MAX_MEM_MB, FLUTTER_RAILS_FORCE
EOF
}

resolve_abs() {
  target=$1
  if [ -d "$target" ]; then
    (cd "$target" && pwd -P)
  else
    parent=$(dirname "$target")
    base=$(basename "$target")
    if [ -d "$parent" ]; then
      printf '%s/%s\n' "$(cd "$parent" && pwd -P)" "$base"
    else
      printf '%s\n' "$target"
    fi
  fi
}

normalize_agent() {
  case "$1" in
    agents|codex|antigravity) printf 'agents' ;;
    claude|claude-code) printf 'claude-code' ;;
    cursor) printf 'cursor' ;;
    gemini|gemini-cli) printf 'gemini-cli' ;;
    opencode) printf 'opencode' ;;
    windsurf) printf 'windsurf' ;;
    copilot|github-copilot) printf 'copilot' ;;
    hermes|hermes-agent) printf 'hermes' ;;
    roo|roo-code) printf 'roo' ;;
    cline) printf 'cline' ;;
    *) printf '' ;;
  esac
}

ALL_AGENTS="agents claude-code cursor gemini-cli opencode windsurf copilot hermes roo cline"

agent_target_dir() {
  agent=$1
  sc=$2
  proj=$3
  xdg="${XDG_CONFIG_HOME:-$HOME/.config}"
  hermes_home="${HERMES_HOME:-$HOME/.hermes}"
  if [ "$sc" = "project" ]; then
    case "$agent" in
      agents) printf '%s/.agents/skills/%s' "$proj" "$SKILL_NAME" ;;
      claude-code) printf '%s/.claude/skills/%s' "$proj" "$SKILL_NAME" ;;
      cursor) printf '%s/.cursor/skills/%s' "$proj" "$SKILL_NAME" ;;
      gemini-cli) printf '%s/.gemini/skills/%s' "$proj" "$SKILL_NAME" ;;
      opencode) printf '%s/.opencode/skills/%s' "$proj" "$SKILL_NAME" ;;
      windsurf) printf '%s/.windsurf/skills/%s' "$proj" "$SKILL_NAME" ;;
      copilot) printf '%s/.github/skills/%s' "$proj" "$SKILL_NAME" ;;
      hermes) printf '%s/.hermes/skills/%s' "$proj" "$SKILL_NAME" ;;
      roo) printf '%s/.roo/skills/%s' "$proj" "$SKILL_NAME" ;;
      cline) printf '%s/.cline/skills/%s' "$proj" "$SKILL_NAME" ;;
    esac
  else
    case "$agent" in
      agents) printf '%s/.agents/skills/%s' "$HOME" "$SKILL_NAME" ;;
      claude-code) printf '%s/.claude/skills/%s' "$HOME" "$SKILL_NAME" ;;
      cursor) printf '%s/.cursor/skills/%s' "$HOME" "$SKILL_NAME" ;;
      gemini-cli) printf '%s/.gemini/skills/%s' "$HOME" "$SKILL_NAME" ;;
      opencode) printf '%s/opencode/skills/%s' "$xdg" "$SKILL_NAME" ;;
      windsurf) printf '%s/.codeium/windsurf/skills/%s' "$HOME" "$SKILL_NAME" ;;
      copilot) printf '%s/.copilot/skills/%s' "$HOME" "$SKILL_NAME" ;;
      hermes) printf '%s/skills/%s' "$hermes_home" "$SKILL_NAME" ;;
      roo) printf '%s/.roo/skills/%s' "$HOME" "$SKILL_NAME" ;;
      cline) printf '%s/.cline/skills/%s' "$HOME" "$SKILL_NAME" ;;
    esac
  fi
}

agent_detected() {
  agent=$1
  xdg="${XDG_CONFIG_HOME:-$HOME/.config}"
  hermes_home="${HERMES_HOME:-$HOME/.hermes}"
  case "$agent" in
    agents) return 0 ;;
    claude-code)
      [ -d "$HOME/.claude" ] || command -v claude >/dev/null 2>&1 ;;
    cursor)
      [ -d "$HOME/.cursor" ] || command -v cursor >/dev/null 2>&1 ;;
    gemini-cli)
      [ -d "$HOME/.gemini" ] || command -v gemini >/dev/null 2>&1 ;;
    opencode)
      [ -d "$xdg/opencode" ] || command -v opencode >/dev/null 2>&1 ;;
    windsurf)
      [ -d "$HOME/.codeium/windsurf" ] ;;
    copilot)
      [ -d "$HOME/.copilot" ] ;;
    hermes)
      [ -d "$hermes_home" ] || command -v hermes >/dev/null 2>&1 ;;
    roo)
      [ -d "$HOME/.roo" ] ;;
    cline)
      [ -d "$HOME/.cline" ] ;;
    *) return 1 ;;
  esac
}

detect_memory() {
  total_mb=0
  avail_mb=0

  if [ -r /proc/meminfo ]; then
    mem_out=$(awk '
      /^MemTotal:/ { total = $2 }
      /^MemAvailable:/ { avail = $2 }
      /^MemFree:/ { free = $2 }
      /^Buffers:/ { buf = $2 }
      /^Cached:/ { cache = $2 }
      END {
        if (avail == 0 && (free + buf + cache) > 0) avail = free + buf + cache
        printf "%d %d\n", int(total / 1024), int(avail / 1024)
      }
    ' /proc/meminfo 2>/dev/null || printf '0 0\n')
    parsed_total=${mem_out%% *}
    parsed_avail=${mem_out#* }
    if [ "${parsed_total:-0}" -gt 0 ] 2>/dev/null; then
      total_mb=$parsed_total
      avail_mb=${parsed_avail:-0}
    fi
  elif command -v sysctl >/dev/null 2>&1 && command -v vm_stat >/dev/null 2>&1; then
    total_bytes=$(sysctl -n hw.memsize 2>/dev/null || printf '0')
    page_size=$(sysctl -n hw.pagesize 2>/dev/null || printf '0')
    if [ "$total_bytes" -gt 0 ] 2>/dev/null; then
      total_mb=$(awk -v b="$total_bytes" 'BEGIN { printf "%d", int(b / 1048576) }')
      avail_mb=$(vm_stat 2>/dev/null | awk -v ps="$page_size" '
        BEGIN { pages = 0; psize = ps + 0 }
        /page size of [0-9]+ bytes/ {
          for (i = 1; i <= NF; i++) {
            if ($i == "of") { psize = $(i + 1) + 0 }
          }
        }
        /^Pages (free|inactive|speculative|purgeable):/ {
          val = $NF
          gsub(/\./, "", val)
          pages += val + 0
        }
        END {
          if (psize <= 0) psize = 4096
          printf "%d", int((pages * psize) / 1048576)
        }
      ')
    fi
  fi
}

clamp_int() {
  val=$1
  min_v=$2
  max_v=$3
  if [ "$val" -lt "$min_v" ]; then
    printf '%d' "$min_v"
  elif [ "$val" -gt "$max_v" ]; then
    printf '%d' "$max_v"
  else
    printf '%d' "$val"
  fi
}

compute_profile() {
  if [ "$total_mb" -le 0 ] 2>/dev/null || [ "$avail_mb" -le 0 ] 2>/dev/null; then
    mem_profile="medium"
    heap_mb=1024
    default_resolve=1
    recommended_jobs=2
    return
  fi

  quarter=$((avail_mb / 4))
  if [ "$avail_mb" -lt 2048 ] || [ "$total_mb" -le 8192 ]; then
    mem_profile="low"
    heap_mb=$(clamp_int "$quarter" 256 512)
    default_resolve=0
    recommended_jobs=1
  elif [ "$avail_mb" -lt 6144 ]; then
    mem_profile="medium"
    heap_mb=$(clamp_int "$quarter" 512 1024)
    default_resolve=1
    recommended_jobs=2
  else
    mem_profile="high"
    heap_mb=$(clamp_int "$quarter" 1024 2048)
    default_resolve=1
    recommended_jobs=4
  fi
}

append_unique_agent() {
  candidate=$1
  case " $selected_agents " in
    *" $candidate "*) ;;
    *) selected_agents="${selected_agents:+$selected_agents }$candidate" ;;
  esac
}

# Parse CLI flags.
while [ $# -gt 0 ]; do
  case "$1" in
    --global)
      scope="global"
      shift
      ;;
    --project)
      scope="project"
      if [ $# -ge 2 ]; then
        case "$2" in
          -*) shift ;;
          *) project_dir=$2; shift 2 ;;
        esac
      else
        shift
      fi
      ;;
    --project=*)
      scope="project"
      project_dir=${1#--project=}
      shift
      ;;
    --agent)
      if [ $# -lt 2 ]; then
        printf 'Error: --agent requires a value.\n' >&2
        exit 64
      fi
      requested_agents="${requested_agents:+$requested_agents,}$2"
      shift 2
      ;;
    --agent=*)
      requested_agents="${requested_agents:+$requested_agents,}${1#--agent=}"
      shift
      ;;
    --all)
      install_all=1
      shift
      ;;
    --copy)
      use_copy=1
      shift
      ;;
    --with-tool)
      with_tool=1
      shift
      ;;
    --max-memory-mb)
      if [ $# -lt 2 ]; then
        printf 'Error: --max-memory-mb requires a value.\n' >&2
        exit 64
      fi
      max_mem_override=$2
      shift 2
      ;;
    --max-memory-mb=*)
      max_mem_override=${1#--max-memory-mb=}
      shift
      ;;
    --ref)
      if [ $# -lt 2 ]; then
        printf 'Error: --ref requires a value.\n' >&2
        exit 64
      fi
      ref=$2
      shift 2
      ;;
    --ref=*)
      ref=${1#--ref=}
      shift
      ;;
    --source)
      if [ $# -lt 2 ]; then
        printf 'Error: --source requires a value.\n' >&2
        exit 64
      fi
      source_dir=$2
      shift 2
      ;;
    --source=*)
      source_dir=${1#--source=}
      shift
      ;;
    --dry-run)
      dry_run=1
      shift
      ;;
    --list-agents)
      list_agents=1
      shift
      ;;
    --uninstall)
      uninstall=1
      shift
      ;;
    --force)
      force=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      printf 'Error: unknown option: %s\n' "$1" >&2
      usage >&2
      exit 64
      ;;
  esac
done

case "$scope" in
  global|project) ;;
  *)
    printf 'Error: invalid scope "%s" (expected global or project).\n' "$scope" >&2
    exit 64
    ;;
esac

if [ "$scope" = "project" ]; then
  if [ ! -d "$project_dir" ]; then
    printf 'Error: project directory does not exist: %s\n' "$project_dir" >&2
    exit 64
  fi
  project_dir=$(resolve_abs "$project_dir")
fi

if [ "$list_agents" -eq 1 ]; then
  printf 'Supported harnesses (%s scope):\n' "$scope"
  for a in $ALL_AGENTS; do
    det="no"
    if agent_detected "$a"; then det="yes"; fi
    printf '  %-12s detected=%-3s path=%s\n' "$a" "$det" "$(agent_target_dir "$a" "$scope" "$project_dir")"
  done
  exit 0
fi

detect_memory
compute_profile

if [ -n "$max_mem_override" ]; then
  case "$max_mem_override" in
    ''|*[!0-9]*)
      printf 'Error: --max-memory-mb must be a positive integer (>= 64).\n' >&2
      exit 64
      ;;
  esac
  if [ "$max_mem_override" -lt 64 ]; then
    printf 'Error: --max-memory-mb must be >= 64.\n' >&2
    exit 64
  fi
  heap_mb=$max_mem_override
fi

# Resolve target harnesses. Canonical is always `agents`.
selected_agents="agents"
if [ "$install_all" -eq 1 ]; then
  for a in $ALL_AGENTS; do
    append_unique_agent "$a"
  done
elif [ -n "$requested_agents" ]; then
  old_ifs=$IFS
  IFS=','
  for raw in $requested_agents; do
    raw_trimmed=$(printf '%s' "$raw" | tr -d '[:space:]')
    if [ -z "$raw_trimmed" ]; then continue; fi
    norm=$(normalize_agent "$raw_trimmed")
    if [ -z "$norm" ]; then
      IFS=$old_ifs
      printf 'Error: unknown agent "%s". Run --list-agents to see valid names.\n' "$raw_trimmed" >&2
      exit 64
    fi
    append_unique_agent "$norm"
  done
  IFS=$old_ifs
else
  for a in $ALL_AGENTS; do
    if agent_detected "$a"; then
      append_unique_agent "$a"
    fi
  done
fi

canonical_dir=$(agent_target_dir "agents" "$scope" "$project_dir")

print_memory_summary() {
  if [ "$total_mb" -gt 0 ] && [ "$avail_mb" -gt 0 ]; then
    printf 'RAM: %d MB free / %d MB total | profile=%s | heap=%d MB | resolve_default=%s | -j %d\n' \
      "$avail_mb" "$total_mb" "$mem_profile" "$heap_mb" \
      "$([ "$default_resolve" -eq 1 ] && printf 'on' || printf 'off')" \
      "$recommended_jobs"
  else
    printf 'RAM: unknown | profile=%s | heap=%d MB | resolve_default=on | -j %d\n' \
      "$mem_profile" "$heap_mb" "$recommended_jobs"
  fi
}

is_symlink_to() {
  link_path=$1
  expected_target=$2
  [ -L "$link_path" ] || return 1
  actual=$(readlink "$link_path" 2>/dev/null || printf '')
  [ -n "$actual" ] || return 1
  [ "$actual" = "$expected_target" ]
}

is_managed_dir() {
  dir_path=$1
  [ -d "$dir_path" ] && [ ! -L "$dir_path" ] && [ -f "$dir_path/$MANIFEST_NAME" ]
}

do_uninstall() {
  printf 'Uninstalling %s (%s scope)...\n' "$SKILL_NAME" "$scope"
  removed=0
  for a in $ALL_AGENTS; do
    if [ "$a" = "agents" ]; then continue; fi
    target=$(agent_target_dir "$a" "$scope" "$project_dir")
    if is_symlink_to "$target" "$canonical_dir"; then
      if [ "$dry_run" -eq 1 ]; then
        printf '  [dry-run] would remove symlink: %s\n' "$target"
      else
        rm -f "$target"
        printf '  removed symlink: %s\n' "$target"
      fi
      removed=$((removed + 1))
    elif is_managed_dir "$target"; then
      if [ "$dry_run" -eq 1 ]; then
        printf '  [dry-run] would remove managed copy: %s\n' "$target"
      else
        rm -rf "$target"
        printf '  removed managed copy: %s\n' "$target"
      fi
      removed=$((removed + 1))
    fi
  done

  if is_managed_dir "$canonical_dir"; then
    if [ "$dry_run" -eq 1 ]; then
      printf '  [dry-run] would remove canonical dir: %s\n' "$canonical_dir"
    else
      rm -rf "$canonical_dir"
      printf '  removed canonical dir: %s\n' "$canonical_dir"
    fi
    removed=$((removed + 1))
  elif [ -e "$canonical_dir" ] || [ -L "$canonical_dir" ]; then
    printf '  skipped unmanaged path: %s (use --force to remove manually)\n' "$canonical_dir" >&2
  fi

  if [ "$removed" -eq 0 ]; then
    printf 'Nothing managed to remove.\n'
  fi
}

if [ "$uninstall" -eq 1 ]; then
  do_uninstall
  exit 0
fi

print_memory_summary
printf 'Scope: %s | Canonical: %s | Mode: %s\n' \
  "$scope" "$canonical_dir" "$([ "$use_copy" -eq 1 ] && printf 'copy' || printf 'symlink')"
printf 'Harnesses: %s\n' "$selected_agents"

if [ "$dry_run" -eq 1 ]; then
  printf 'Planned actions:\n'
  printf '  [dry-run] install runtime payload -> %s\n' "$canonical_dir"
  for a in $selected_agents; do
    if [ "$a" = "agents" ]; then continue; fi
    target=$(agent_target_dir "$a" "$scope" "$project_dir")
    if [ "$use_copy" -eq 1 ]; then
      printf '  [dry-run] copy -> %s\n' "$target"
    else
      printf '  [dry-run] symlink -> %s (target: %s)\n' "$target" "$canonical_dir"
    fi
  done
  if [ "$with_tool" -eq 1 ]; then
    printf '  [dry-run] prepare tool/ dependencies and compile AOT binary into bin/ if Dart exists and RAM >= %d MB\n' "$MIN_TOOL_AVAIL_MB"
  fi
  exit 0
fi

# Safety check on canonical directory before touching anything.
if [ -e "$canonical_dir" ] || [ -L "$canonical_dir" ]; then
  if is_managed_dir "$canonical_dir"; then
    :
  elif [ "$force" -eq 1 ]; then
    printf 'Warning: overwriting existing unmanaged path %s (--force).\n' "$canonical_dir" >&2
  else
    printf 'Error: %s already exists and was not installed by this script.\n' "$canonical_dir" >&2
    printf 'Inspect local changes, then re-run with --force to replace it.\n' >&2
    exit 1
  fi
fi

# Obtain source files into staging_src.
tmp_root=$(mktemp -d "${TMPDIR:-/tmp}/flutter-rails.XXXXXX")
staging_src=""

if [ -n "$source_dir" ]; then
  if [ ! -f "$source_dir/SKILL.md" ]; then
    printf 'Error: --source directory does not contain SKILL.md: %s\n' "$source_dir" >&2
    exit 64
  fi
  staging_src=$(resolve_abs "$source_dir")
  printf 'Source: local directory (%s)\n' "$staging_src"
else
  tarball_url="https://github.com/$REPO_OWNER/$REPO_NAME/archive/$ref.tar.gz"
  archive_path="$tmp_root/skill.tar.gz"
  downloaded=0

  if command -v curl >/dev/null 2>&1 && command -v tar >/dev/null 2>&1; then
    printf 'Downloading %s ...\n' "$tarball_url"
    if curl -fsSL "$tarball_url" -o "$archive_path"; then
      downloaded=1
    fi
  elif command -v wget >/dev/null 2>&1 && command -v tar >/dev/null 2>&1; then
    printf 'Downloading %s ...\n' "$tarball_url"
    if wget -qO "$archive_path" "$tarball_url"; then
      downloaded=1
    fi
  fi

  if [ "$downloaded" -eq 1 ]; then
    extract_dir="$tmp_root/extract"
    mkdir -p "$extract_dir"
    tar -xzf "$archive_path" -C "$extract_dir"
    for d in "$extract_dir"/*; do
      if [ -d "$d" ] && [ -f "$d/SKILL.md" ]; then
        staging_src=$d
        break
      fi
    done
  elif command -v git >/dev/null 2>&1; then
    clone_dir="$tmp_root/repo"
    printf 'Falling back to shallow git clone (ref: %s)...\n' "$ref"
    if git clone --depth 1 --branch "$ref" "https://github.com/$REPO_OWNER/$REPO_NAME.git" "$clone_dir" 2>/dev/null; then
      staging_src=$clone_dir
    else
      git clone --depth 1 "https://github.com/$REPO_OWNER/$REPO_NAME.git" "$clone_dir"
      (cd "$clone_dir" && git checkout --quiet "$ref")
      staging_src=$clone_dir
    fi
  else
    printf 'Error: need curl/wget + tar (or git) to download the skill.\n' >&2
    exit 1
  fi

  if [ -z "$staging_src" ] || [ ! -f "$staging_src/SKILL.md" ]; then
    printf 'Error: downloaded archive did not contain SKILL.md.\n' >&2
    exit 1
  fi
fi

# Build lightweight runtime payload (excludes .git, assets, examples, tool/test, docs).
copy_runtime_payload() {
  src=$1
  dst=$2
  mkdir -p "$dst"

  for f in SKILL.md engineering-guide.md LICENSE; do
    if [ -f "$src/$f" ]; then
      cp "$src/$f" "$dst/$f"
    fi
  done

  for dir in modes references templates scripts; do
    if [ -d "$src/$dir" ]; then
      cp -R "$src/$dir" "$dst/$dir"
    fi
  done

  if [ -d "$src/tool" ]; then
    mkdir -p "$dst/tool"
    for tf in pubspec.yaml pubspec.lock analysis_options.yaml; do
      if [ -f "$src/tool/$tf" ]; then
        cp "$src/tool/$tf" "$dst/tool/$tf"
      fi
    done
    for td in bin lib; do
      if [ -d "$src/tool/$td" ]; then
        cp -R "$src/tool/$td" "$dst/tool/$td"
      fi
    done
  fi

  if [ -f "$dst/scripts/run-audit.sh" ]; then
    chmod +x "$dst/scripts/run-audit.sh"
  fi

  cat > "$dst/$MANIFEST_NAME" <<EOF
name=$SKILL_NAME
repo=$REPO_OWNER/$REPO_NAME
ref=$ref
scope=$scope
installed_at=$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || printf 'unknown')
memory_profile=$mem_profile
EOF
}

payload_dir="$tmp_root/payload"
copy_runtime_payload "$staging_src" "$payload_dir"

# Replace canonical directory atomically via staging sibling when possible.
canonical_parent=$(dirname "$canonical_dir")
mkdir -p "$canonical_parent"
rm -rf "$canonical_dir"
mv "$payload_dir" "$canonical_dir"
printf 'Installed canonical skill -> %s\n' "$canonical_dir"

# Link or copy to remaining harnesses.
for a in $selected_agents; do
  if [ "$a" = "agents" ]; then continue; fi
  target=$(agent_target_dir "$a" "$scope" "$project_dir")
  target_parent=$(dirname "$target")

  if [ -e "$target" ] || [ -L "$target" ]; then
    if is_symlink_to "$target" "$canonical_dir" || is_managed_dir "$target"; then
      rm -rf "$target"
    elif [ "$force" -eq 1 ]; then
      printf 'Warning: replacing unmanaged path %s (--force).\n' "$target" >&2
      rm -rf "$target"
    else
      printf 'Warning: skipping %s (%s exists and is unmanaged; use --force to replace).\n' "$a" "$target" >&2
      continue
    fi
  fi

  mkdir -p "$target_parent"
  if [ "$use_copy" -eq 1 ]; then
    cp -R "$canonical_dir" "$target"
    printf '  copied [%s] -> %s\n' "$a" "$target"
  else
    ln -s "$canonical_dir" "$target"
    printf '  linked [%s] -> %s\n' "$a" "$target"
  fi
done

# Optional lazy preparation of Dart audit tool dependencies.
if [ "$with_tool" -eq 1 ]; then
  if ! command -v dart >/dev/null 2>&1; then
    printf 'Skipping tool prep: dart SDK not found on PATH (skill instructions still work).\n' >&2
  elif [ "$force" -ne 1 ] && [ "$avail_mb" -gt 0 ] && [ "$avail_mb" -lt "$MIN_TOOL_AVAIL_MB" ]; then
    printf 'Skipping tool prep: %d MB free RAM < %d MB threshold (re-run with --with-tool --force to override).\n' \
      "$avail_mb" "$MIN_TOOL_AVAIL_MB" >&2
  else
    printf 'Preparing audit tool dependencies (heap=%d MB)...\n' "$heap_mb"
    if [ -f "$canonical_dir/tool/pubspec.yaml" ]; then
      dart --old_gen_heap_size="$heap_mb" pub get --directory "$canonical_dir/tool" --enforce-lockfile
      mkdir -p "$canonical_dir/bin"
      if [ -f "$canonical_dir/tool/bin/flutter_rails_audit.dart" ]; then
        printf 'Compiling native AOT binary -> %s/bin/flutter_rails_audit ...\n' "$canonical_dir"
        if dart compile exe "$canonical_dir/tool/bin/flutter_rails_audit.dart" -o "$canonical_dir/bin/flutter_rails_audit"; then
          chmod +x "$canonical_dir/bin/flutter_rails_audit"
          printf 'Compiled native AOT binary -> %s/bin/flutter_rails_audit\n' "$canonical_dir"
        else
          rm -f "$canonical_dir/bin/flutter_rails_audit"
          printf 'Warning: AOT compilation failed; wrapper will fall back to dart run.\n' >&2
        fi
      fi
    fi
  fi
fi

# Report approximate installed footprint.
size_kb=$(du -sk "$canonical_dir" 2>/dev/null | awk '{ print $1 }' || printf '?')
printf 'Done. Disk footprint: ~%s KB (canonical + lightweight symlinks).\n' "$size_kb"
printf 'Run audit safely with: %s/scripts/run-audit.sh --root <dart-or-flutter-project>\n' "$canonical_dir"
