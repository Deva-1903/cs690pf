#!/usr/bin/env bash
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$ROOT/env/setup_paths.sh"

print_run_metadata "mytkowicz perf stat" "$@"

OUT_DIR="$ROOT/data/mytkowicz/perf"
mkdir -p "$OUT_DIR"
BENCH_DIR="$SCRIPT_DIR/layout_bench"
BIN="$BENCH_DIR/layout_sensitive"
BENCH_ITERS="${BENCH_ITERS:-5000000}"
EVENTS="${EVENTS:-cycles,instructions,branches,branch-misses,cache-misses,L1-icache-load-misses}"

if ! command -v perf >/dev/null 2>&1; then
  printf 'perf not available; perf/TMA skipped.\n' | tee "$OUT_DIR/perf_unavailable.txt"
  exit 0
fi

if [ ! -x "$BIN" ]; then
  if command -v make >/dev/null 2>&1; then
    make -C "$BENCH_DIR"
  else
    cc="${CC:-gcc}"
    "$cc" -O2 -g -std=c11 -Wall -Wextra -Wno-unused-parameter -o "$BIN" "$BENCH_DIR/layout_sensitive.c"
  fi
fi

pick_paddings() {
  local summary_csv="$ROOT/data/mytkowicz/layout_summary.csv"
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
    vals = [0, best, worst]
    print(" ".join(str(v) for v in dict.fromkeys(vals)))
PY
  else
    printf '0 4096 16384'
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

SUMMARY="$OUT_DIR/perf_stat_summary.csv"
printf 'padding_bytes,event,value,unit,raw_file,exit_code\n' > "$SUMMARY"

PADDINGS="$(pick_paddings)"
printf 'perf stat paddings: %s\n' "$PADDINGS"

for padding in $PADDINGS; do
  pad_value="$(make_pad "$padding")"
  raw_file="$OUT_DIR/perf_stat_pad_${padding}.txt"
  err_file="$OUT_DIR/perf_stat_pad_${padding}.stderr.txt"
  PAD="$pad_value" BENCH_ITERS="$BENCH_ITERS" perf stat -x, -e "$EVENTS" -o "$raw_file" "$BIN" > "$OUT_DIR/perf_stat_pad_${padding}.stdout.txt" 2> "$err_file"
  exit_code="$?"
  if [ "$exit_code" -ne 0 ]; then
    printf 'perf stat failed for padding=%s exit=%s. See %s and %s\n' "$padding" "$exit_code" "$raw_file" "$err_file" | tee -a "$OUT_DIR/perf_stat_errors.txt"
  fi
  awk -F, -v pad="$padding" -v file="$raw_file" -v code="$exit_code" '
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
        printf "%s,%s,%s,%s,%s,%s\n", pad, event, value, unit, file, code
      }
    }
  ' "$raw_file" >> "$SUMMARY"
done

printf 'perf stat summary: %s\n' "$SUMMARY"
