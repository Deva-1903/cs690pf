#!/usr/bin/env bash
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/setup_paths.sh"

ROOT="$PERF_REPRO_ROOT"
OUT_DIR="$ROOT/data/hardware"
mkdir -p "$OUT_DIR"

HOST="$(hostname 2>/dev/null || printf unknown)"
STAMP="$(date '+%Y%m%d_%H%M%S')"
OUT_FILE="$OUT_DIR/hardware_${HOST}_${STAMP}.txt"

run_section() {
  local title="$1"
  shift
  printf '\n===== %s =====\n' "$title"
  "$@" 2>&1 || printf 'command failed: %s\n' "$*"
}

{
  print_run_metadata "hardware collection" "$@"

  run_section "uname" uname -a

  if command -v lscpu >/dev/null 2>&1; then
    run_section "lscpu" lscpu
    run_section "lscpu cache lines" sh -c "lscpu | grep -Ei 'cache|socket|core|thread|numa|model name|architecture|cpu\\(s\\)'"
  else
    printf '\n===== lscpu =====\nnot available\n'
  fi

  if [ -r /proc/cpuinfo ]; then
    run_section "cpuinfo summary" sh -c "grep -m 1 -E 'model name|Hardware|Processor' /proc/cpuinfo; grep -c '^processor' /proc/cpuinfo; grep -m 1 -E 'cpu MHz|cache size' /proc/cpuinfo"
  elif command -v sysctl >/dev/null 2>&1; then
    run_section "sysctl cpu summary" sh -c "sysctl -n machdep.cpu.brand_string 2>/dev/null; sysctl -n hw.ncpu 2>/dev/null; sysctl -n hw.cpufrequency 2>/dev/null"
  else
    printf '\n===== cpu summary =====\nnot available\n'
  fi

  if [ -r /proc/meminfo ]; then
    run_section "memory info" sh -c "grep -E 'MemTotal|MemFree|MemAvailable|SwapTotal|SwapFree' /proc/meminfo"
  elif command -v sysctl >/dev/null 2>&1; then
    run_section "memory info" sh -c "sysctl -n hw.memsize 2>/dev/null"
  else
    printf '\n===== memory info =====\nnot available\n'
  fi

  if command -v gcc >/dev/null 2>&1; then
    run_section "gcc version" gcc --version
  else
    printf '\n===== gcc version =====\nnot available\n'
  fi

  if command -v clang >/dev/null 2>&1; then
    run_section "clang version" clang --version
  else
    printf '\n===== clang version =====\nnot available\n'
  fi

  if command -v perf >/dev/null 2>&1; then
    run_section "perf availability" perf --version
    run_section "perf stat smoke test" perf stat true
  else
    printf '\n===== perf availability =====\nnot available\n'
  fi

  if command -v valgrind >/dev/null 2>&1; then
    run_section "valgrind availability" valgrind --version
  else
    printf '\n===== valgrind availability =====\nnot available\n'
  fi
} | tee "$OUT_FILE"

printf '\nSaved hardware report: %s\n' "$OUT_FILE"
