#!/usr/bin/env bash

# Source this file from scripts to use local, no-sudo tool installs.
# It intentionally avoids assuming Linux-only commands so the repo can be
# smoke-tested elsewhere, then rerun on the EdLab Linux machines.

perf_repro_repo_root() {
  local source_path="${BASH_SOURCE[0]:-$0}"
  local script_dir
  script_dir="$(cd "$(dirname "$source_path")" && pwd)"
  (cd "$script_dir/.." && pwd)
}

PERF_REPRO_ROOT="${PERF_REPRO_ROOT:-$(perf_repro_repo_root)}"
PERF_REPRO_PREFIX="${PERF_REPRO_PREFIX:-$HOME/.local/perf-repro}"

export PATH="$PERF_REPRO_ROOT/third_party/install/bin:$PERF_REPRO_PREFIX/bin:$PATH"
export LD_LIBRARY_PATH="$PERF_REPRO_ROOT/third_party/install/lib:$PERF_REPRO_ROOT/third_party/install/lib64:$PERF_REPRO_PREFIX/lib:$PERF_REPRO_PREFIX/lib64:${LD_LIBRARY_PATH:-}"
export PKG_CONFIG_PATH="$PERF_REPRO_ROOT/third_party/install/lib/pkgconfig:$PERF_REPRO_ROOT/third_party/install/lib64/pkgconfig:$PERF_REPRO_PREFIX/lib/pkgconfig:$PERF_REPRO_PREFIX/lib64/pkgconfig:${PKG_CONFIG_PATH:-}"

first_available() {
  local candidate
  for candidate in "$@"; do
    if command -v "$candidate" >/dev/null 2>&1; then
      command -v "$candidate"
      return 0
    fi
  done
  return 1
}

git_commit_or_unknown() {
  local root="${1:-$PERF_REPRO_ROOT}"
  if command -v git >/dev/null 2>&1 && git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    git -C "$root" rev-parse --short HEAD 2>/dev/null || printf 'unknown'
  else
    printf 'unknown'
  fi
}

cpu_model_string() {
  if command -v lscpu >/dev/null 2>&1; then
    lscpu 2>/dev/null | awk -F: '/Model name/ {gsub(/^[ \t]+/, "", $2); print $2; exit}'
  elif [ -r /proc/cpuinfo ]; then
    awk -F: '/model name/ {gsub(/^[ \t]+/, "", $2); print $2; exit}' /proc/cpuinfo
  elif command -v sysctl >/dev/null 2>&1; then
    sysctl -n machdep.cpu.brand_string 2>/dev/null || printf 'unknown'
  else
    printf 'unknown'
  fi
}

core_count_string() {
  if command -v getconf >/dev/null 2>&1; then
    getconf _NPROCESSORS_ONLN 2>/dev/null && return 0
  fi
  if command -v nproc >/dev/null 2>&1; then
    nproc 2>/dev/null && return 0
  fi
  if command -v sysctl >/dev/null 2>&1; then
    sysctl -n hw.ncpu 2>/dev/null && return 0
  fi
  printf 'unknown'
}

compiler_version_string() {
  if command -v gcc >/dev/null 2>&1; then
    gcc --version 2>/dev/null | head -n 1
  elif command -v clang >/dev/null 2>&1; then
    clang --version 2>/dev/null | head -n 1
  else
    printf 'unknown'
  fi
}

print_run_metadata() {
  local label="${1:-script}"
  shift || true
  printf '=== %s metadata ===\n' "$label"
  printf 'hostname: %s\n' "$(hostname 2>/dev/null || printf unknown)"
  printf 'date: %s\n' "$(date '+%Y-%m-%dT%H:%M:%S%z')"
  printf 'git_commit: %s\n' "$(git_commit_or_unknown "$PERF_REPRO_ROOT")"
  printf 'cpu_model: %s\n' "$(cpu_model_string)"
  printf 'core_count: %s\n' "$(core_count_string)"
  printf 'kernel: %s\n' "$(uname -a 2>/dev/null || printf unknown)"
  printf 'compiler: %s\n' "$(compiler_version_string)"
  printf 'command_line: %s\n' "$0 $*"
  printf 'repo_root: %s\n' "$PERF_REPRO_ROOT"
  printf '\n'
}

csv_escape() {
  local value="${1:-}"
  value="${value//$'\n'/ }"
  value="${value//$'\r'/ }"
  value="${value//\"/\"\"}"
  printf '"%s"' "$value"
}
