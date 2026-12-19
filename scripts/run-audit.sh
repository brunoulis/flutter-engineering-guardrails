#!/bin/sh
set -eu

# RAM-safe wrapper for tool/bin/flutter_rails_audit.dart.
# All wrapper notices go to stderr so stdout stays clean for JSON/SARIF output.

CRITICAL_AVAIL_MB=384

resolve_dir() {
  target=$1
  (cd "$target" 2>/dev/null && pwd -P)
}

script_path=$0
case "$script_path" in
  */*) script_dir=$(resolve_dir "${script_path%/*}") ;;
  *) script_dir=$(resolve_dir ".") ;;
esac
skill_dir=$(resolve_dir "$script_dir/..")
tool_dir="$skill_dir/tool"
audit_entry="$tool_dir/bin/flutter_rails_audit.dart"

if [ ! -f "$audit_entry" ]; then
  printf 'Error: audit entry point not found at %s\n' "$audit_entry" >&2
  exit 1
fi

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
  # Sets: mem_profile, heap_mb, default_resolve, recommended_jobs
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

detect_memory
compute_profile

# Allow explicit heap override via environment variable.
if [ -n "${FLUTTER_RAILS_MAX_MEM_MB:-}" ]; then
  case "$FLUTTER_RAILS_MAX_MEM_MB" in
    ''|*[!0-9]*)
      printf 'Error: FLUTTER_RAILS_MAX_MEM_MB must be a positive integer (>= 64).\n' >&2
      exit 64
      ;;
  esac
  if [ "$FLUTTER_RAILS_MAX_MEM_MB" -lt 64 ]; then
    printf 'Error: FLUTTER_RAILS_MAX_MEM_MB must be >= 64.\n' >&2
    exit 64
  fi
  heap_mb=$FLUTTER_RAILS_MAX_MEM_MB
fi

# Inspect user arguments so we never override explicit flags.
has_help=0
has_resolve_flag=0
has_max_mem_flag=0
has_low_mem_flag=0
for arg in "$@"; do
  case "$arg" in
    -h|--help) has_help=1 ;;
    --resolve|--no-resolve) has_resolve_flag=1 ;;
    --max-memory-mb|--max-memory-mb=*) has_max_mem_flag=1 ;;
    --low-memory) has_low_mem_flag=1 ;;
  esac
done

# Print-memory diagnostic? Handled cleanly without needing Dart.
if [ "${FLUTTER_RAILS_PRINT_MEMORY:-0}" = "1" ]; then
  printf 'total_mb=%d avail_mb=%d profile=%s heap_mb=%d default_resolve=%d recommended_jobs=%d\n' \
    "$total_mb" "$avail_mb" "$mem_profile" "$heap_mb" "$default_resolve" "$recommended_jobs" >&2
  exit 0
fi

# Guard against critically low RAM unless forced or just asking for help.
if [ "$has_help" -eq 0 ] && [ "${FLUTTER_RAILS_FORCE_MEM:-0}" != "1" ]; then
  if [ "$avail_mb" -gt 0 ] && [ "$avail_mb" -lt "$CRITICAL_AVAIL_MB" ]; then
    printf 'Error: only %d MB RAM available (minimum %d MB to launch Dart safely).\n' \
      "$avail_mb" "$CRITICAL_AVAIL_MB" >&2
    printf 'Use lightweight rg / git grep fallback searches from references/refactor-audit.md,\n' >&2
    printf 'free memory and retry, or set FLUTTER_RAILS_FORCE_MEM=1 to override.\n' >&2
    exit 75
  fi
fi

if ! command -v dart >/dev/null 2>&1; then
  printf 'Error: dart SDK not found on PATH.\n' >&2
  printf 'Fallback: run the rg / git grep patterns in %s/references/refactor-audit.md.\n' \
    "$skill_dir" >&2
  exit 127
fi

if [ "$total_mb" -gt 0 ] && [ "$avail_mb" -gt 0 ]; then
  printf '[flutter-rails] RAM: %d MB free / %d MB total | profile=%s | heap=%d MB | recommended -j %d\n' \
    "$avail_mb" "$total_mb" "$mem_profile" "$heap_mb" "$recommended_jobs" >&2
else
  printf '[flutter-rails] RAM: unknown | profile=%s | heap=%d MB | recommended -j %d\n' \
    "$mem_profile" "$heap_mb" "$recommended_jobs" >&2
fi

# Lazy dependency preparation (only when missing and not merely requesting --help).
if [ "$has_help" -eq 0 ] && [ ! -f "$tool_dir/.dart_tool/package_config.json" ]; then
  printf '[flutter-rails] Preparing tool dependencies (dart pub get --enforce-lockfile)...\n' >&2
  dart --old_gen_heap_size="$heap_mb" pub get --directory "$tool_dir" --enforce-lockfile >&2
fi

# Build extra arguments without mutating caller's flags.
set -- --old_gen_heap_size="$heap_mb" "$audit_entry" "$@"

if [ "$has_help" -eq 0 ]; then
  if [ "$has_max_mem_flag" -eq 0 ]; then
    set -- "$@" --max-memory-mb "$heap_mb"
  fi
  if [ "$mem_profile" = "low" ] && [ "$has_resolve_flag" -eq 0 ] && [ "$has_low_mem_flag" -eq 0 ]; then
    printf '[flutter-rails] Low-memory profile: adding --no-resolve to avoid analyzer spikes.\n' >&2
    set -- "$@" --no-resolve
  fi
fi

if command -v nice >/dev/null 2>&1; then
  exec nice -n 10 dart "$@"
fi
exec dart "$@"
