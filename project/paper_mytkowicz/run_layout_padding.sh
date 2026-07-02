#!/usr/bin/env bash
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$ROOT/env/setup_paths.sh"

print_run_metadata "mytkowicz layout padding" "$@"

OUT_DIR="$ROOT/data/mytkowicz"
mkdir -p "$OUT_DIR"
CSV="$OUT_DIR/layout_runs.csv"
LOG="$OUT_DIR/layout_run_log.txt"
BENCH_DIR="$SCRIPT_DIR/layout_bench"
BIN="$BENCH_DIR/layout_sensitive"

PADDINGS="${PADDINGS:-0 64 128 256 512 1024 2048 4096 8192 16384}"
REPS="${REPS:-30}"
BENCH_ITERS="${BENCH_ITERS:-20000000}"
CPU_PIN_CORE="${CPU_PIN_CORE:-0}"
DISABLE_ASLR="${DISABLE_ASLR:-1}"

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
    printf 'No C compiler found. Cannot build benchmark.\n' | tee -a "$LOG"
    return 1
  }

  if command -v make >/dev/null 2>&1; then
    printf 'Building benchmark with make CC=%s...\n' "$cc" | tee -a "$LOG"
    make -C "$BENCH_DIR" CC="$cc"
  else
    printf 'make not found; building benchmark directly with %s...\n' "$cc" | tee -a "$LOG"
    "$cc" -O2 -g -std=c11 -Wall -Wextra -Wno-unused-parameter -o "$BIN" "$BENCH_DIR/layout_sensitive.c"
  fi
}

make_pad() {
  local size="$1"
  if [ "$size" -le 0 ]; then
    printf ''
  else
    printf '%*s' "$size" '' | tr ' ' X
  fi
}

extract_elapsed() {
  awk -F= '/^elapsed_seconds=/ {print $2; exit}'
}

prefix_string() {
  local text=""
  if [ "${#ASLR_PREFIX[@]}" -gt 0 ]; then
    text="$text ${ASLR_PREFIX[*]}"
  fi
  if [ "${#CPU_PREFIX[@]}" -gt 0 ]; then
    text="$text ${CPU_PREFIX[*]}"
  fi
  printf '%s' "${text# }"
}

append_csv_row() {
  local timestamp="$1"
  local hostname_value="$2"
  local padding="$3"
  local run_id="$4"
  local elapsed="$5"
  local command_text="$6"
  local aslr_mode="$7"
  local cpu_pin="$8"
  local exit_code="$9"
  {
    csv_escape "$timestamp"
    printf ','
    csv_escape "$hostname_value"
    printf ','
    csv_escape "$padding"
    printf ','
    csv_escape "$run_id"
    printf ','
    csv_escape "$elapsed"
    printf ','
    csv_escape "$command_text"
    printf ','
    csv_escape "$aslr_mode"
    printf ','
    csv_escape "$cpu_pin"
    printf ','
    csv_escape "$exit_code"
    printf '\n'
  } >> "$CSV"
}

if ! build_benchmark; then
  printf 'Benchmark build failed. See %s\n' "$LOG"
  exit 0
fi

if [ ! -f "$CSV" ]; then
  printf 'timestamp,hostname,padding_bytes,run_id,elapsed_seconds,command,aslr_mode,cpu_pin,exit_code\n' > "$CSV"
fi

ASLR_MODE="not_requested"
ASLR_PREFIX=()
if [ "$DISABLE_ASLR" != "0" ]; then
  if command -v setarch >/dev/null 2>&1; then
    ARCH="$(uname -m)"
    ASLR_TEST_ERR="$OUT_DIR/setarch_test_error.txt"
    if setarch "$ARCH" -R true > /dev/null 2> "$ASLR_TEST_ERR"; then
      ASLR_PREFIX=(setarch "$ARCH" -R)
      ASLR_MODE="setarch_R"
    else
      ASLR_MODE="setarch_R_failed"
      printf 'setarch ASLR disable failed; continuing without it. Error saved to %s\n' "$ASLR_TEST_ERR" | tee -a "$LOG"
    fi
  else
    ASLR_MODE="setarch_unavailable"
  fi
fi

CPU_PREFIX=()
CPU_PIN="none"
if command -v taskset >/dev/null 2>&1; then
  TASKSET_TEST_ERR="$OUT_DIR/taskset_test_error.txt"
  if taskset -c "$CPU_PIN_CORE" true > /dev/null 2> "$TASKSET_TEST_ERR"; then
    CPU_PREFIX=(taskset -c "$CPU_PIN_CORE")
    CPU_PIN="taskset:$CPU_PIN_CORE"
  else
    CPU_PIN="taskset_failed"
    printf 'taskset CPU pinning failed; continuing without it. Error saved to %s\n' "$TASKSET_TEST_ERR" | tee -a "$LOG"
  fi
fi

printf 'Writing raw timing rows to %s\n' "$CSV"
printf 'Paddings: %s\n' "$PADDINGS"
printf 'Repetitions per padding: %s\n' "$REPS"
printf 'Benchmark iterations per run: %s\n' "$BENCH_ITERS"
printf 'ASLR mode: %s\n' "$ASLR_MODE"
printf 'CPU pin: %s\n' "$CPU_PIN"

HOST="$(hostname 2>/dev/null || printf unknown)"
for padding in $PADDINGS; do
  pad_value="$(make_pad "$padding")"
  for run_id in $(seq 1 "$REPS"); do
    timestamp="$(date '+%Y-%m-%dT%H:%M:%S%z')"
    CMD=()
    if [ "${#ASLR_PREFIX[@]}" -gt 0 ]; then
      CMD+=("${ASLR_PREFIX[@]}")
    fi
    if [ "${#CPU_PREFIX[@]}" -gt 0 ]; then
      CMD+=("${CPU_PREFIX[@]}")
    fi
    CMD+=("$BIN")
    prefix_text="$(prefix_string)"
    command_text="PAD=<${padding} bytes> BENCH_ITERS=$BENCH_ITERS ${prefix_text:+$prefix_text }$BIN"
    output="$(
      PAD="$pad_value" BENCH_ITERS="$BENCH_ITERS" "${CMD[@]}" 2>&1
    )"
    exit_code="$?"
    elapsed="$(printf '%s\n' "$output" | extract_elapsed)"
    if [ "$exit_code" -ne 0 ]; then
      printf '[padding=%s run=%s] failed with exit %s\n%s\n' "$padding" "$run_id" "$exit_code" "$output" >> "$LOG"
    fi
    append_csv_row "$timestamp" "$HOST" "$padding" "$run_id" "$elapsed" "$command_text" "$ASLR_MODE" "$CPU_PIN" "$exit_code"
    printf 'padding=%s run=%s elapsed=%s exit=%s\n' "$padding" "$run_id" "${elapsed:-NA}" "$exit_code"
  done
done

printf '\nCompleted layout-padding runs. Raw CSV: %s\n' "$CSV"
printf 'Next command: %s\n' "$ROOT/paper_mytkowicz/analyze_layout.py"
