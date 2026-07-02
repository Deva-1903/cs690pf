#!/usr/bin/env bash
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$ROOT/env/setup_paths.sh"

print_run_metadata "mytkowicz cachegrind" "$@"

OUT_DIR="$ROOT/data/mytkowicz/cachegrind"
mkdir -p "$OUT_DIR"
SUMMARY="$OUT_DIR/cachegrind_summary.csv"
BENCH_DIR="$SCRIPT_DIR/layout_bench"
BIN="$BENCH_DIR/layout_sensitive"
BENCH_ITERS="${BENCH_ITERS:-1000000}"

if ! command -v valgrind >/dev/null 2>&1; then
  printf 'valgrind not available; Cachegrind skipped.\n' | tee "$OUT_DIR/cachegrind_unavailable.txt"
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

parse_summary() {
  local file="$1"
  awk '
    /^summary:/ {
      for (i = 2; i <= NF; i++) vals[i-1] = $i
      ir = vals[1]
      i1 = vals[2]
      il = vals[3]
      dr = vals[5]
      dlr = vals[6]
      dw = vals[8]
      dlw = vals[9]
      bcm = vals[11]
      bim = vals[13]
      d1 = dr + dw
      ll = il + dlr + dlw
      bm = bcm + bim
      printf "%s,%s,%s,%s,%s", ir, i1, d1, ll, bm
    }
  ' "$file"
}

printf 'padding_bytes,ir,i1_misses,d1_misses,ll_misses,branch_misses,output_file,exit_code\n' > "$SUMMARY"

PADDINGS="$(pick_paddings)"
printf 'Cachegrind paddings: %s\n' "$PADDINGS"

for padding in $PADDINGS; do
  pad_value="$(make_pad "$padding")"
  out_file="$OUT_DIR/cachegrind_pad_${padding}.out"
  log_file="$OUT_DIR/cachegrind_pad_${padding}.log"
  PAD="$pad_value" BENCH_ITERS="$BENCH_ITERS" valgrind \
    --tool=cachegrind \
    --branch-sim=yes \
    --cachegrind-out-file="$out_file" \
    "$BIN" > "$log_file" 2>&1
  exit_code="$?"
  parsed="$(parse_summary "$out_file")"
  if [ -z "$parsed" ]; then
    parsed=",,,,"
  fi
  printf '%s,%s,%s,%s\n' "$padding" "$parsed" "$out_file" "$exit_code" >> "$SUMMARY"
  printf 'padding=%s cachegrind_exit=%s output=%s\n' "$padding" "$exit_code" "$out_file"
done

printf 'Cachegrind summary: %s\n' "$SUMMARY"
