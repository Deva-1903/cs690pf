#!/usr/bin/env bash
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$ROOT/env/setup_paths.sh"

print_run_metadata "mytkowicz sqlite fixed-flags perf stat" "$@"

OUT_DIR="$ROOT/data/mytkowicz_sqlite/perf"
mkdir -p "$OUT_DIR"
SUMMARY="$OUT_DIR/sqlite_perf_stat_summary.csv"
BIN="$SCRIPT_DIR/sqlite_layout/sqlite_layout_bench_fixed"

SQLITE_LAYOUT_ACCOUNTS="${SQLITE_LAYOUT_ACCOUNTS:-25000}"
SQLITE_LAYOUT_TXNS="${SQLITE_LAYOUT_TXNS:-100000}"
SQLITE_LAYOUT_QUERY_REPS="${SQLITE_LAYOUT_QUERY_REPS:-250}"
SQLITE_LAYOUT_DB="${SQLITE_LAYOUT_DB:-:memory:}"
CPU_PIN_CORE="${CPU_PIN_CORE:-0}"
DISABLE_ASLR="${DISABLE_ASLR:-1}"
EVENTS="${EVENTS:-cycles,instructions,branches,branch-misses,cache-misses,L1-icache-load-misses}"

if ! command -v perf >/dev/null 2>&1; then
  printf 'perf not available; SQLite perf/TMA skipped.\n' | tee "$OUT_DIR/perf_unavailable.txt"
  exit 0
fi

if [ ! -x "$BIN" ]; then
  printf 'SQLite fixed benchmark missing; building via run_sqlite_layout_padding.sh with REPS=0.\n'
  REPS=0 PADDINGS="0" "$SCRIPT_DIR/run_sqlite_layout_padding.sh"
fi
if [ ! -x "$BIN" ]; then
  printf 'SQLite fixed benchmark still missing; cannot run perf.\n' | tee "$OUT_DIR/perf_build_failed.txt"
  exit 0
fi

pick_paddings() {
  local summary_csv="$ROOT/data/mytkowicz_sqlite/sqlite_layout_summary.csv"
  if [ -f "$summary_csv" ]; then
    python3 - "$summary_csv" <<'PY'
import csv
import sys
rows = []
with open(sys.argv[1], newline="") as f:
    for row in csv.DictReader(f):
        try:
            rows.append((int(row["padding_bytes"]), float(row["mean_seconds"])))
        except Exception:
            pass
if rows:
    best = min(rows, key=lambda x: x[1])[0]
    worst = max(rows, key=lambda x: x[1])[0]
    print(" ".join(str(v) for v in dict.fromkeys([best, worst])))
else:
    print("0 4096")
PY
  else
    printf '0 4096'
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

ASLR_PREFIX=()
ASLR_MODE="not_requested"
if [ "$DISABLE_ASLR" != "0" ] && command -v setarch >/dev/null 2>&1; then
  ARCH="$(uname -m)"
  if setarch "$ARCH" -R true >/dev/null 2> "$OUT_DIR/setarch_test_error.txt"; then
    ASLR_PREFIX=(setarch "$ARCH" -R)
    ASLR_MODE="setarch_R"
  else
    ASLR_MODE="setarch_R_failed"
  fi
fi

CPU_PREFIX=()
CPU_PIN="none"
if command -v taskset >/dev/null 2>&1; then
  if taskset -c "$CPU_PIN_CORE" true >/dev/null 2> "$OUT_DIR/taskset_test_error.txt"; then
    CPU_PREFIX=(taskset -c "$CPU_PIN_CORE")
    CPU_PIN="taskset:$CPU_PIN_CORE"
  else
    CPU_PIN="taskset_failed"
  fi
fi

printf 'padding_bytes,event,value,unit,raw_file,exit_code,aslr_mode,cpu_pin\n' > "$SUMMARY"

PADDINGS="$(pick_paddings)"
printf 'SQLite fixed perf stat paddings: %s\n' "$PADDINGS"
printf 'Events: %s\n' "$EVENTS"
for padding in $PADDINGS; do
  pad_value="$(make_pad "$padding")"
  raw_file="$OUT_DIR/perf_stat_pad_${padding}.txt"
  stdout_file="$OUT_DIR/perf_stat_pad_${padding}.stdout.txt"
  stderr_file="$OUT_DIR/perf_stat_pad_${padding}.stderr.txt"
  CMD=("${ASLR_PREFIX[@]}" "${CPU_PREFIX[@]}" "$BIN" --accounts "$SQLITE_LAYOUT_ACCOUNTS" --txns "$SQLITE_LAYOUT_TXNS" --query-reps "$SQLITE_LAYOUT_QUERY_REPS" --database "$SQLITE_LAYOUT_DB")
  PAD="$pad_value" perf stat -x, -e "$EVENTS" -o "$raw_file" -- "${CMD[@]}" > "$stdout_file" 2> "$stderr_file"
  exit_code="$?"
  if [ "$exit_code" -ne 0 ]; then
    printf 'perf stat failed for padding=%s exit=%s. See %s and %s\n' "$padding" "$exit_code" "$raw_file" "$stderr_file" | tee -a "$OUT_DIR/perf_stat_errors.txt"
  fi
  awk -F, -v pad="$padding" -v file="$raw_file" -v code="$exit_code" -v aslr="$ASLR_MODE" -v pin="$CPU_PIN" '
    /^[ \t]*#/ { next }
    NF >= 3 {
      value=$1; unit=$2; event=$3
      gsub(/^[ \t]+|[ \t]+$/, "", value)
      gsub(/^[ \t]+|[ \t]+$/, "", unit)
      gsub(/^[ \t]+|[ \t]+$/, "", event)
      if (event != "" && value !~ /not supported|not counted|<not/) {
        gsub(/,/, "", value)
        printf "%s,%s,%s,%s,%s,%s,%s,%s\n", pad, event, value, unit, file, code, aslr, pin
      }
    }
  ' "$raw_file" >> "$SUMMARY"
done

printf 'SQLite perf stat summary: %s\n' "$SUMMARY"
