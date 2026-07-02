#!/usr/bin/env bash
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$ROOT/env/setup_paths.sh"

print_run_metadata "hoard perf c2c" "$@"

OUT_DIR="$ROOT/data/hoard"
C2C_DIR="$OUT_DIR/perf_c2c"
BENCH_DIR="$SCRIPT_DIR/benchmarks"
BIN="$BENCH_DIR/false_sharing"
mkdir -p "$OUT_DIR" "$C2C_DIR"

ERROR_FILE="$OUT_DIR/perf_c2c_error.txt"
STAT_SUMMARY="$OUT_DIR/perf_stat_false_sharing.csv"
THREADS="${THREADS:-4}"
FALSE_ITERS="${FALSE_ITERS:-30000000}"
FALSE_OBJECT_SIZE="${FALSE_OBJECT_SIZE:-16}"
FS_ALLOC_MODE="${FS_ALLOC_MODE:-thread}"
CACHE_LINE_SIZE="${CACHE_LINE_SIZE:-64}"
PIN_CORES="${PIN_CORES:-1}"
PERF_ALLOCATORS="${PERF_ALLOCATORS:-glibc jemalloc mimalloc hoard}"

{
  printf '\n===== perf c2c run %s =====\n' "$(date '+%Y-%m-%dT%H:%M:%S%z')"
  printf 'command_line: %s\n' "$0 $*"
} >> "$ERROR_FILE"
if [ ! -f "$STAT_SUMMARY" ]; then
  printf 'timestamp,hostname,allocator,event,value,unit,raw_file,exit_code\n' > "$STAT_SUMMARY"
fi

choose_compiler() {
  if command -v gcc >/dev/null 2>&1; then
    printf 'gcc'
  elif command -v clang >/dev/null 2>&1; then
    printf 'clang'
  else
    return 1
  fi
}

build_benchmark() {
  local cc
  cc="$(choose_compiler)" || {
    printf 'No C compiler found. Cannot build false-sharing benchmark.\n' | tee -a "$ERROR_FILE"
    return 1
  }
  if command -v make >/dev/null 2>&1; then
    make -C "$BENCH_DIR" CC="$cc" false_sharing
  else
    "$cc" -O2 -g -std=c11 -Wall -Wextra -Wno-unused-parameter -pthread -o "$BIN" "$BENCH_DIR/false_sharing.c" -pthread
  fi
}

find_allocator_lib() {
  local prefix="$1"
  local pattern="$2"
  find -L "$prefix" -type f \( -name "$pattern.so" -o -name "$pattern.so.*" -o -name "$pattern.dylib" \) 2>/dev/null | sort | head -n 1
}

allocator_lib() {
  case "$1" in
    glibc) printf '' ;;
    jemalloc) find_allocator_lib "$ROOT/third_party/install/jemalloc" "libjemalloc" ;;
    mimalloc) find_allocator_lib "$ROOT/third_party/install/mimalloc" "libmimalloc" ;;
    hoard) find_allocator_lib "$ROOT/third_party/install/hoard" "libhoard" ;;
    *) printf '' ;;
  esac
}

taskset_prefix() {
  TASKSET_CMD=()
  CPU_PIN="none"
  if [ "$PIN_CORES" = "0" ]; then
    return 0
  fi
  if command -v taskset >/dev/null 2>&1; then
    local last=$((THREADS - 1))
    local range="0"
    if [ "$last" -gt 0 ]; then
      range="0-$last"
    fi
    if taskset -c "$range" true >/dev/null 2>> "$ERROR_FILE"; then
      TASKSET_CMD=(taskset -c "$range")
      CPU_PIN="taskset:$range"
    else
      TASKSET_CMD=()
      CPU_PIN="taskset_failed:$range"
    fi
  else
    CPU_PIN="taskset_unavailable"
  fi
}

bench_command_with_allocator() {
  local preload="$1"
  shift
  if [ -n "$preload" ]; then
    if [ "$(uname -s)" = "Darwin" ]; then
      BENCH_CMD=(env DYLD_INSERT_LIBRARIES="$preload" DYLD_FORCE_FLAT_NAMESPACE=1 "$@")
    else
      BENCH_CMD=(env LD_PRELOAD="$preload" "$@")
    fi
  else
    BENCH_CMD=("$@")
  fi
}

append_stat_rows() {
  local allocator="$1"
  local raw_file="$2"
  local exit_code="$3"
  local timestamp
  local host
  timestamp="$(date '+%Y-%m-%dT%H:%M:%S%z')"
  host="$(hostname 2>/dev/null || printf unknown)"
  awk -F, -v ts="$timestamp" -v host="$host" -v alloc="$allocator" -v file="$raw_file" -v code="$exit_code" '
    /^[ \t]*#/ { next }
    NF >= 3 {
      value=$1
      unit=$2
      event=$3
      gsub(/^[ \t]+|[ \t]+$/, "", value)
      gsub(/^[ \t]+|[ \t]+$/, "", unit)
      gsub(/^[ \t]+|[ \t]+$/, "", event)
      if (event != "" && value !~ /not supported|not counted|<not/) {
        gsub(/,/, "", value)
        gsub(/"/, "\"\"", value)
        printf "\"%s\",\"%s\",\"%s\",\"%s\",\"%s\",\"%s\",\"%s\",\"%s\"\n", ts, host, alloc, event, value, unit, file, code
      }
    }
  ' "$raw_file" >> "$STAT_SUMMARY"
}

try_perf_stat() {
  local allocator="$1"
  local preload="$2"
  local base="$C2C_DIR/perf_stat_${allocator}"
  local stdout_file="${base}.stdout.txt"
  local stderr_file="${base}.stderr.txt"
  local raw_file="${base}.csv"
  local events="cycles,instructions,cache-references,cache-misses,branches,branch-misses,LLC-load-misses,LLC-store-misses"

  taskset_prefix
  CMD=("${TASKSET_CMD[@]}" "$BIN" --threads "$THREADS" --iterations "$FALSE_ITERS" --object-size "$FALSE_OBJECT_SIZE" --cache-line "$CACHE_LINE_SIZE" --alloc-mode "$FS_ALLOC_MODE")
  bench_command_with_allocator "$preload" "${CMD[@]}"
  perf stat -x, -e "$events" -o "$raw_file" -- "${BENCH_CMD[@]}" > "$stdout_file" 2> "$stderr_file"
  local rc="$?"
  if [ "$rc" -ne 0 ]; then
    printf 'perf stat with LLC events failed for %s exit=%s; retrying generic events. See %s\n' "$allocator" "$rc" "$stderr_file" | tee -a "$ERROR_FILE"
    events="cycles,instructions,cache-references,cache-misses,branches,branch-misses"
    perf stat -x, -e "$events" -o "$raw_file" -- "${BENCH_CMD[@]}" > "$stdout_file" 2> "$stderr_file"
    rc="$?"
  fi
  if [ "$rc" -ne 0 ]; then
    printf 'perf stat failed for %s exit=%s. Raw=%s stderr=%s\n' "$allocator" "$rc" "$raw_file" "$stderr_file" | tee -a "$ERROR_FILE"
  fi
  append_stat_rows "$allocator" "$raw_file" "$rc"
}

if ! command -v perf >/dev/null 2>&1; then
  printf 'perf not available; cannot run perf c2c or perf stat fallback.\n' | tee -a "$ERROR_FILE"
  exit 0
fi

if ! build_benchmark; then
  printf 'Benchmark build failed; cannot run perf c2c.\n' | tee -a "$ERROR_FILE"
  exit 0
fi

for allocator in $PERF_ALLOCATORS; do
  preload="$(allocator_lib "$allocator")"
  if [ "$allocator" != "glibc" ] && [ -z "$preload" ]; then
    printf 'Skipping %s for perf c2c because its preload library was not found.\n' "$allocator" | tee -a "$ERROR_FILE"
    continue
  fi

  taskset_prefix
  data_file="$C2C_DIR/${allocator}.perf.data"
  report_file="$C2C_DIR/${allocator}_c2c_report.txt"
  stdout_file="$C2C_DIR/${allocator}_c2c_record.stdout.txt"
  stderr_file="$C2C_DIR/${allocator}_c2c_record.stderr.txt"
  CMD=("${TASKSET_CMD[@]}" "$BIN" --threads "$THREADS" --iterations "$FALSE_ITERS" --object-size "$FALSE_OBJECT_SIZE" --cache-line "$CACHE_LINE_SIZE" --alloc-mode "$FS_ALLOC_MODE")
  bench_command_with_allocator "$preload" "${CMD[@]}"

  printf 'Trying perf c2c for allocator=%s preload=%s cpu_pin=%s\n' "$allocator" "${preload:-none}" "$CPU_PIN"
  perf c2c record -o "$data_file" -- "${BENCH_CMD[@]}" > "$stdout_file" 2> "$stderr_file"
  rc="$?"
  if [ "$rc" -ne 0 ]; then
    printf 'perf c2c record failed for %s exit=%s. See %s and %s\n' "$allocator" "$rc" "$stdout_file" "$stderr_file" | tee -a "$ERROR_FILE"
    try_perf_stat "$allocator" "$preload"
    continue
  fi

  perf c2c report -i "$data_file" --stdio > "$report_file" 2>> "$ERROR_FILE"
  report_rc="$?"
  if [ "$report_rc" -ne 0 ]; then
    printf 'perf c2c report failed for %s exit=%s. Falling back to perf stat.\n' "$allocator" "$report_rc" | tee -a "$ERROR_FILE"
    try_perf_stat "$allocator" "$preload"
  else
    printf 'perf c2c report saved: %s\n' "$report_file"
  fi
done

printf '\nperf c2c error/fallback log: %s\n' "$ERROR_FILE"
printf 'perf stat fallback summary: %s\n' "$STAT_SUMMARY"
