#!/usr/bin/env bash
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$ROOT/env/setup_paths.sh"

print_run_metadata "mytkowicz sqlite O2/O3 padding comparison" "$@"

OUT_DIR="$ROOT/data/mytkowicz_sqlite"
SRC_DIR="$ROOT/third_party/src"
BENCH_DIR="$SCRIPT_DIR/sqlite_layout"
mkdir -p "$OUT_DIR" "$SRC_DIR" "$ROOT/plots/mytkowicz"

CSV="$OUT_DIR/sqlite_o2_o3_padding_runs.csv"
LOG="$OUT_DIR/sqlite_o2_o3_padding_run_log.txt"
BUILD_INFO="$OUT_DIR/sqlite_o2_o3_build_info.csv"
CSV_HEADER='timestamp,hostname,opt_level,padding_bytes,run_id,elapsed_seconds,command,aslr_mode,cpu_pin,exit_code,sqlite_build_mode,sqlite_version,accounts,transactions,query_reps,database,binary_path,cflags'

SQLITE_YEAR="${SQLITE_YEAR:-2026}"
SQLITE_VERSION_NUM="${SQLITE_VERSION_NUM:-3530100}"
SQLITE_URL="${SQLITE_URL:-https://www.sqlite.org/${SQLITE_YEAR}/sqlite-autoconf-${SQLITE_VERSION_NUM}.tar.gz}"
SQLITE_SRC_PATH="${SQLITE_SRC_PATH:-}"
USE_SYSTEM_SQLITE="${USE_SYSTEM_SQLITE:-0}"
OPT_LEVELS="${OPT_LEVELS:-O2 O3}"

PADDINGS="${PADDINGS:-0 64 128 256 512 1024 2048 4096 8192 16384}"
REPS="${REPS:-30}"
CPU_PIN_CORE="${CPU_PIN_CORE:-0}"
DISABLE_ASLR="${DISABLE_ASLR:-1}"
SQLITE_LAYOUT_ACCOUNTS="${SQLITE_LAYOUT_ACCOUNTS:-25000}"
SQLITE_LAYOUT_TXNS="${SQLITE_LAYOUT_TXNS:-100000}"
SQLITE_LAYOUT_QUERY_REPS="${SQLITE_LAYOUT_QUERY_REPS:-250}"
SQLITE_LAYOUT_DB="${SQLITE_LAYOUT_DB:-:memory:}"

case "$REPS" in
  ''|*[!0-9]*) printf 'REPS must be a non-negative integer, got %s\n' "$REPS" | tee -a "$LOG"; exit 2 ;;
esac

choose_compiler() {
  if command -v gcc >/dev/null 2>&1; then
    printf 'gcc'
  elif command -v clang >/dev/null 2>&1; then
    printf 'clang'
  else
    return 1
  fi
}

opt_flag() {
  case "$1" in
    O2|-O2) printf -- '-O2' ;;
    O3|-O3) printf -- '-O3' ;;
    *) printf 'Unsupported OPT_LEVEL=%s; expected O2 or O3\n' "$1" | tee -a "$LOG"; return 1 ;;
  esac
}

binary_for_opt() {
  local opt="${1#-}"
  printf '%s/sqlite_layout_bench_%s' "$BENCH_DIR" "$opt"
}

fetch_url() {
  local url="$1"
  local dest="$2"
  if [ -f "$dest" ]; then
    printf 'Using existing SQLite archive: %s\n' "$dest" | tee -a "$LOG"
    return 0
  fi
  if command -v curl >/dev/null 2>&1; then
    curl -L --fail -o "$dest" "$url" >> "$LOG" 2>&1
  elif command -v wget >/dev/null 2>&1; then
    wget -O "$dest" "$url" >> "$LOG" 2>&1
  else
    printf 'No curl or wget available for %s\n' "$url" | tee -a "$LOG"
    return 1
  fi
}

find_existing_sqlite_source() {
  local candidate
  for candidate in "$SRC_DIR"/sqlite-autoconf-*; do
    if [ -f "$candidate/sqlite3.c" ] && [ -f "$candidate/sqlite3.h" ]; then
      printf '%s\n' "$candidate"
    fi
  done | sort | tail -n 1
}

prepare_local_sqlite() {
  SQLITE_C=""
  SQLITE_INC=""
  SQLITE_BUILD_MODE="local-amalgamation"
  if [ -n "$SQLITE_SRC_PATH" ]; then
    if [ -f "$SQLITE_SRC_PATH/sqlite3.c" ] && [ -f "$SQLITE_SRC_PATH/sqlite3.h" ]; then
      SQLITE_C="$SQLITE_SRC_PATH/sqlite3.c"
      SQLITE_INC="$SQLITE_SRC_PATH"
      return 0
    fi
    printf 'SQLITE_SRC_PATH=%s does not contain sqlite3.c/sqlite3.h\n' "$SQLITE_SRC_PATH" | tee -a "$LOG"
    return 1
  fi

  local existing
  existing="$(find_existing_sqlite_source)"
  if [ -n "$existing" ]; then
    printf 'Using existing local SQLite source: %s\n' "$existing" | tee -a "$LOG"
    SQLITE_C="$existing/sqlite3.c"
    SQLITE_INC="$existing"
    return 0
  fi

  local src="$SRC_DIR/sqlite-autoconf-${SQLITE_VERSION_NUM}"
  local archive="$SRC_DIR/sqlite-autoconf-${SQLITE_VERSION_NUM}.tar.gz"
  if [ ! -f "$src/sqlite3.c" ] || [ ! -f "$src/sqlite3.h" ]; then
    fetch_url "$SQLITE_URL" "$archive" || return 1
    tar -xzf "$archive" -C "$SRC_DIR" >> "$LOG" 2>&1 || return 1
  fi
  SQLITE_C="$src/sqlite3.c"
  SQLITE_INC="$src"
  return 0
}

sqlite_version_for_binary() {
  local bin="$1"
  "$bin" --accounts 10 --txns 20 --query-reps 1 2>/dev/null | awk -F= '/^sqlite_version=/ {print $2; exit}'
}

build_benchmarks() {
  local cc
  cc="$(choose_compiler)" || {
    printf 'No C compiler found. Cannot build SQLite layout benchmark.\n' | tee -a "$LOG"
    return 1
  }
  if [ "$USE_SYSTEM_SQLITE" != "1" ] && prepare_local_sqlite; then
    SQLITE_BUILD_MODE="local-amalgamation"
  else
    SQLITE_BUILD_MODE="system-libsqlite3"
    SQLITE_C=""
    SQLITE_INC=""
    printf 'Falling back to system sqlite3 headers/library. This is documented, but local amalgamation is preferred.\n' | tee -a "$LOG"
  fi
  printf 'opt_level,binary_path,sqlite_build_mode,sqlite_version,compiler,cflags,sqlite_c,sqlite_include,sqlite_url\n' > "$BUILD_INFO"

  local opt flag bin cflags rc sqlite_version
  for opt in $OPT_LEVELS; do
    opt="${opt#-}"
    flag="$(opt_flag "$opt")" || return 1
    bin="$(binary_for_opt "$opt")"
    cflags="$flag -g -std=c11 -Wall -Wextra -Wno-unused-parameter"
    if [ "$SQLITE_BUILD_MODE" = "local-amalgamation" ]; then
      "$cc" $cflags -DSQLITE_THREADSAFE=0 -DSQLITE_OMIT_LOAD_EXTENSION -I"$SQLITE_INC" \
        -o "$bin" "$BENCH_DIR/sqlite_layout_bench.c" "$SQLITE_C" -lm -ldl -lpthread >> "$LOG" 2>&1
    else
      "$cc" $cflags -o "$bin" "$BENCH_DIR/sqlite_layout_bench.c" -lsqlite3 -lm -ldl -lpthread >> "$LOG" 2>&1
    fi
    rc="$?"
    if [ "$rc" -ne 0 ]; then
      printf 'Build failed for %s exit=%s. See %s\n' "$opt" "$rc" "$LOG" | tee -a "$LOG"
      return "$rc"
    fi
    sqlite_version="$(sqlite_version_for_binary "$bin")"
    {
      csv_escape "$opt"; printf ','
      csv_escape "$bin"; printf ','
      csv_escape "$SQLITE_BUILD_MODE"; printf ','
      csv_escape "$sqlite_version"; printf ','
      csv_escape "$cc"; printf ','
      csv_escape "$cflags"; printf ','
      csv_escape "${SQLITE_C:-system}"; printf ','
      csv_escape "${SQLITE_INC:-system}"; printf ','
      csv_escape "$SQLITE_URL"; printf '\n'
    } >> "$BUILD_INFO"
  done
}

ensure_csv_header() {
  if [ ! -f "$CSV" ]; then
    printf '%s\n' "$CSV_HEADER" > "$CSV"
    return 0
  fi
  current_header="$(head -n 1 "$CSV")"
  if [ "$current_header" = "$CSV_HEADER" ]; then
    return 0
  fi
  line_count="$(wc -l < "$CSV" | tr -d ' ')"
  if [ "$line_count" -le 1 ]; then
    printf '%s\n' "$CSV_HEADER" > "$CSV"
  else
    backup="$OUT_DIR/sqlite_o2_o3_padding_runs_schema_backup_$(date '+%Y%m%d_%H%M%S').csv"
    mv "$CSV" "$backup"
    printf 'Existing O2/O3 CSV had old schema and data rows; moved to %s\n' "$backup" | tee -a "$LOG"
    printf '%s\n' "$CSV_HEADER" > "$CSV"
  fi
}

build_info_field() {
  local opt="$1"
  local field="$2"
  python3 - "$BUILD_INFO" "$opt" "$field" <<'PY'
import csv
import sys
path, opt, field = sys.argv[1:4]
with open(path, newline="") as f:
    for row in csv.DictReader(f):
        if row.get("opt_level") == opt:
            print(row.get(field, ""))
            break
PY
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
  local opt="$3"
  local padding="$4"
  local run_id="$5"
  local elapsed="$6"
  local command_text="$7"
  local aslr_mode="$8"
  local cpu_pin="$9"
  local exit_code="${10}"
  local sqlite_build_mode="${11}"
  local sqlite_version="${12}"
  local binary_path="${13}"
  local cflags="${14}"
  {
    csv_escape "$timestamp"; printf ','
    csv_escape "$hostname_value"; printf ','
    csv_escape "$opt"; printf ','
    csv_escape "$padding"; printf ','
    csv_escape "$run_id"; printf ','
    csv_escape "$elapsed"; printf ','
    csv_escape "$command_text"; printf ','
    csv_escape "$aslr_mode"; printf ','
    csv_escape "$cpu_pin"; printf ','
    csv_escape "$exit_code"; printf ','
    csv_escape "$sqlite_build_mode"; printf ','
    csv_escape "$sqlite_version"; printf ','
    csv_escape "$SQLITE_LAYOUT_ACCOUNTS"; printf ','
    csv_escape "$SQLITE_LAYOUT_TXNS"; printf ','
    csv_escape "$SQLITE_LAYOUT_QUERY_REPS"; printf ','
    csv_escape "$SQLITE_LAYOUT_DB"; printf ','
    csv_escape "$binary_path"; printf ','
    csv_escape "$cflags"; printf '\n'
  } >> "$CSV"
}

if ! build_benchmarks; then
  printf 'Benchmark build failed. See %s\n' "$LOG"
  exit 0
fi
ensure_csv_header

ASLR_MODE="not_requested"
ASLR_PREFIX=()
if [ "$DISABLE_ASLR" != "0" ]; then
  if command -v setarch >/dev/null 2>&1; then
    ARCH="$(uname -m)"
    ASLR_TEST_ERR="$OUT_DIR/setarch_test_error.txt"
    if setarch "$ARCH" -R true >/dev/null 2> "$ASLR_TEST_ERR"; then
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
  if taskset -c "$CPU_PIN_CORE" true >/dev/null 2> "$TASKSET_TEST_ERR"; then
    CPU_PREFIX=(taskset -c "$CPU_PIN_CORE")
    CPU_PIN="taskset:$CPU_PIN_CORE"
  else
    CPU_PIN="taskset_failed"
    printf 'taskset CPU pinning failed; continuing without it. Error saved to %s\n' "$TASKSET_TEST_ERR" | tee -a "$LOG"
  fi
else
  CPU_PIN="taskset_unavailable"
fi

printf 'Writing SQLite O2/O3 padding rows to %s\n' "$CSV"
printf 'Opt levels: %s\n' "$OPT_LEVELS"
printf 'Paddings: %s\n' "$PADDINGS"
printf 'Repetitions per opt/padding: %s\n' "$REPS"
printf 'ASLR mode: %s\n' "$ASLR_MODE"
printf 'CPU pin: %s\n' "$CPU_PIN"

HOST="$(hostname 2>/dev/null || printf unknown)"
for opt in $OPT_LEVELS; do
  opt="${opt#-}"
  bin="$(binary_for_opt "$opt")"
  sqlite_version="$(build_info_field "$opt" sqlite_version)"
  sqlite_build_mode="$(build_info_field "$opt" sqlite_build_mode)"
  cflags="$(build_info_field "$opt" cflags)"
  for padding in $PADDINGS; do
    pad_value="$(make_pad "$padding")"
    for ((run_id = 1; run_id <= REPS; run_id++)); do
      timestamp="$(date '+%Y-%m-%dT%H:%M:%S%z')"
      CMD=()
      if [ "${#ASLR_PREFIX[@]}" -gt 0 ]; then
        CMD+=("${ASLR_PREFIX[@]}")
      fi
      if [ "${#CPU_PREFIX[@]}" -gt 0 ]; then
        CMD+=("${CPU_PREFIX[@]}")
      fi
      CMD+=("$bin" --accounts "$SQLITE_LAYOUT_ACCOUNTS" --txns "$SQLITE_LAYOUT_TXNS" --query-reps "$SQLITE_LAYOUT_QUERY_REPS" --database "$SQLITE_LAYOUT_DB")
      prefix_text="$(prefix_string)"
      command_text="PAD=<${padding} bytes> ${prefix_text:+$prefix_text }$bin --accounts $SQLITE_LAYOUT_ACCOUNTS --txns $SQLITE_LAYOUT_TXNS --query-reps $SQLITE_LAYOUT_QUERY_REPS --database $SQLITE_LAYOUT_DB"
      output="$(
        PAD="$pad_value" "${CMD[@]}" 2>&1
      )"
      exit_code="$?"
      elapsed="$(printf '%s\n' "$output" | extract_elapsed)"
      if [ "$exit_code" -ne 0 ]; then
        printf '[opt=%s padding=%s run=%s] failed exit=%s\n%s\n' "$opt" "$padding" "$run_id" "$exit_code" "$output" >> "$LOG"
      fi
      append_csv_row "$timestamp" "$HOST" "$opt" "$padding" "$run_id" "$elapsed" "$command_text" "$ASLR_MODE" "$CPU_PIN" "$exit_code" "$sqlite_build_mode" "$sqlite_version" "$bin" "$cflags"
      printf 'opt=%s padding=%s run=%s elapsed=%s exit=%s\n' "$opt" "$padding" "$run_id" "${elapsed:-NA}" "$exit_code"
    done
  done
done

printf '\nCompleted SQLite O2/O3 padding runs. Raw CSV: %s\n' "$CSV"
printf 'Next command: %s\n' "$ROOT/paper_mytkowicz/analyze_sqlite_o2_o3.py"
