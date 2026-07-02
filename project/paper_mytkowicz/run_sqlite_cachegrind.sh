#!/usr/bin/env bash
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$ROOT/env/setup_paths.sh"

print_run_metadata "mytkowicz sqlite fixed-flags cachegrind" "$@"

OUT_DIR="$ROOT/data/mytkowicz_sqlite/cachegrind"
mkdir -p "$OUT_DIR"
SUMMARY="$OUT_DIR/sqlite_cachegrind_summary.csv"
PARSE_LOG="$OUT_DIR/sqlite_cachegrind_parse.log"
BIN="$SCRIPT_DIR/sqlite_layout/sqlite_layout_bench_fixed"

SQLITE_LAYOUT_ACCOUNTS="${SQLITE_LAYOUT_ACCOUNTS:-25000}"
SQLITE_LAYOUT_TXNS="${SQLITE_LAYOUT_TXNS:-100000}"
SQLITE_LAYOUT_QUERY_REPS="${SQLITE_LAYOUT_QUERY_REPS:-250}"
SQLITE_LAYOUT_DB="${SQLITE_LAYOUT_DB:-:memory:}"
CPU_PIN_CORE="${CPU_PIN_CORE:-0}"
DISABLE_ASLR="${DISABLE_ASLR:-1}"

if ! command -v valgrind >/dev/null 2>&1; then
  printf 'valgrind not available; SQLite Cachegrind skipped.\n' | tee "$OUT_DIR/cachegrind_unavailable.txt"
  exit 0
fi

if [ ! -x "$BIN" ]; then
  printf 'SQLite fixed benchmark missing; building via run_sqlite_layout_padding.sh with REPS=0.\n'
  REPS=0 PADDINGS="0" "$SCRIPT_DIR/run_sqlite_layout_padding.sh"
fi
if [ ! -x "$BIN" ]; then
  printf 'SQLite fixed benchmark still missing; cannot run Cachegrind.\n' | tee "$OUT_DIR/cachegrind_build_failed.txt"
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

# Parser: try .out (events/summary line) first, then fall back to .log (==PID== summary lines).
# Emits exactly five comma-separated values: ir,i1_misses,d1_misses,ll_misses,branch_misses,
# or empty fields when nothing is parseable. A free-form note about which source was used is
# appended to PARSE_LOG.
parse_cachegrind() {
  local out_file="$1"
  local log_file="$2"
  local parse_log="$3"
  python3 - "$out_file" "$log_file" "$parse_log" <<'PY'
import os, re, sys

out_file, log_file, parse_log = sys.argv[1], sys.argv[2], sys.argv[3]

def log_note(msg):
    try:
        with open(parse_log, "a") as f:
            f.write(msg + "\n")
    except Exception:
        pass

def parse_out(path):
    """Cachegrind .out: events line lists field order; summary line has totals."""
    if not (path and os.path.exists(path) and os.path.getsize(path) > 0):
        return None
    events = None
    summary = None
    try:
        with open(path, "r", errors="replace") as f:
            for line in f:
                if line.startswith("events:") and events is None:
                    events = line.split(":", 1)[1].split()
                elif line.startswith("summary:"):
                    summary = line.split(":", 1)[1].split()
                    break
    except Exception as exc:
        log_note(f"out_parse_error file={path} err={exc}")
        return None
    if not events or not summary or len(summary) < len(events):
        return None
    vals = {events[i]: int(summary[i]) for i in range(len(events))}
    ir = vals.get("Ir", 0)
    i1 = vals.get("I1mr", 0)
    ll_i = vals.get("ILmr", 0)
    d1_r = vals.get("D1mr", 0); d1_w = vals.get("D1mw", 0)
    ll_d_r = vals.get("DLmr", 0); ll_d_w = vals.get("DLmw", 0)
    bcm = vals.get("Bcm", 0); bim = vals.get("Bim", 0)
    return {
        "ir": ir,
        "i1_misses": i1,
        "d1_misses": d1_r + d1_w,
        "ll_misses": ll_i + ll_d_r + ll_d_w,
        "branch_misses": bcm + bim,
        "source": f"out:{path}",
    }

NUM = re.compile(r"([\d,]+)")

def first_int(s):
    m = NUM.search(s)
    if not m:
        return None
    return int(m.group(1).replace(",", ""))

def parse_log(path):
    """Cachegrind --branch-sim=yes stderr summary, captured in the .log file."""
    if not (path and os.path.exists(path) and os.path.getsize(path) > 0):
        return None
    ir = i1 = ll = d1 = bm = None
    try:
        with open(path, "r", errors="replace") as f:
            for line in f:
                line = line.rstrip()
                m = re.search(r"==\d+==\s*I\s+refs:\s*(.+)$", line)
                if m and ir is None:
                    ir = first_int(m.group(1)); continue
                m = re.search(r"==\d+==\s*I1\s+misses:\s*(.+)$", line)
                if m and i1 is None:
                    i1 = first_int(m.group(1)); continue
                m = re.search(r"==\d+==\s*LL\s+misses:\s*(.+)$", line)
                if m and ll is None:
                    ll = first_int(m.group(1)); continue
                m = re.search(r"==\d+==\s*D1\s+misses:\s*(.+)$", line)
                if m and d1 is None:
                    d1 = first_int(m.group(1)); continue
                m = re.search(r"==\d+==\s*Mispredicts:\s*(.+)$", line)
                if m and bm is None:
                    bm = first_int(m.group(1)); continue
    except Exception as exc:
        log_note(f"log_parse_error file={path} err={exc}")
        return None
    if all(v is None for v in (ir, i1, ll, d1, bm)):
        return None
    return {
        "ir": ir if ir is not None else "",
        "i1_misses": i1 if i1 is not None else "",
        "d1_misses": d1 if d1 is not None else "",
        "ll_misses": ll if ll is not None else "",
        "branch_misses": bm if bm is not None else "",
        "source": f"log:{path}",
    }

result = parse_out(out_file)
if result is None:
    result = parse_log(log_file)
if result is None:
    log_note(f"parse_failed out={out_file} log={log_file}")
    print(",,,,")
    sys.exit(0)

log_note(f"parse_ok source={result['source']}")
print(f"{result['ir']},{result['i1_misses']},{result['d1_misses']},{result['ll_misses']},{result['branch_misses']}")
PY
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

: > "$PARSE_LOG"
printf 'padding_bytes,ir,i1_misses,d1_misses,ll_misses,branch_misses,output_file,exit_code,aslr_mode,cpu_pin\n' > "$SUMMARY"

PADDINGS="$(pick_paddings)"
printf 'SQLite fixed Cachegrind paddings: %s\n' "$PADDINGS"
for padding in $PADDINGS; do
  pad_value="$(make_pad "$padding")"
  out_file="$OUT_DIR/cachegrind_pad_${padding}.out"
  log_file="$OUT_DIR/cachegrind_pad_${padding}.log"
  # NOTE: setarch/taskset must wrap valgrind, not be wrapped by it.
  # Putting them inside valgrind produces an execve chain (setarch -> taskset -> bench)
  # that prevents cachegrind from finalizing: no .out file is written and no summary
  # lines reach the .log, even though exit_code is 0.
  BENCH_ARGS=("$BIN" --accounts "$SQLITE_LAYOUT_ACCOUNTS" --txns "$SQLITE_LAYOUT_TXNS" --query-reps "$SQLITE_LAYOUT_QUERY_REPS" --database "$SQLITE_LAYOUT_DB")
  PAD="$pad_value" "${ASLR_PREFIX[@]}" "${CPU_PREFIX[@]}" \
    valgrind --tool=cachegrind --branch-sim=yes --cachegrind-out-file="$out_file" \
    "${BENCH_ARGS[@]}" > "$log_file" 2>&1
  exit_code="$?"
  parsed="$(parse_cachegrind "$out_file" "$log_file" "$PARSE_LOG")"
  if [ -z "$parsed" ]; then
    parsed=",,,,"
  fi
  printf '%s,%s,%s,%s,%s,%s\n' "$padding" "$parsed" "$out_file" "$exit_code" "$ASLR_MODE" "$CPU_PIN" >> "$SUMMARY"
  printf 'padding=%s cachegrind_exit=%s output=%s\n' "$padding" "$exit_code" "$out_file"
done

printf 'SQLite Cachegrind summary: %s\n' "$SUMMARY"
printf 'Cachegrind parse log: %s\n' "$PARSE_LOG"
