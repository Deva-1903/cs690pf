#!/usr/bin/env bash
# Paper 1 -- before/after timing comparison for the SQLite case study.
# EdLab-only.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
EDLAB_REPO_ROOT="$ROOT"
# shellcheck disable=SC1091
source "$ROOT/scripts/edlab_guard.sh"
edlab_require_or_exit "paper1_sqlite_before_after"

OUT_DIR="$ROOT/data/coz"
mkdir -p "$OUT_DIR"
CSV="$OUT_DIR/sqlite_before_after_runs.csv"
LOG="$OUT_DIR/sqlite_before_after_run_log.txt"

REPS="${REPS:-30}"
THREADS_LIST_RAW="${THREADS_LIST:-1 2 4 8}"
THREADS_LIST="$(edlab_cap_threads_list "$THREADS_LIST_RAW")"
INSERTS="${INSERTS:-5000}"
CFLAGS_LABEL="${CFLAGS_LABEL:--O3 -g -fno-omit-frame-pointer -pthread}"

BENCH_BEFORE="${BENCH_BEFORE:-$SCRIPT_DIR/sqlite_case_study/sqlite_threadtest_coz_before}"
BENCH_AFTER="${BENCH_AFTER:-$SCRIPT_DIR/sqlite_case_study/sqlite_threadtest_coz_after}"

{
    printf '=== run_sqlite_before_after_edlab.sh ===\n'
    edlab_run_metadata_block
    printf 'reps=%s threads_list=%s inserts=%s\n' "$REPS" "$THREADS_LIST" "$INSERTS"
    printf 'bench_before=%s\n' "$BENCH_BEFORE"
    printf 'bench_after=%s\n'  "$BENCH_AFTER"
} > "$LOG"

for b in "$BENCH_BEFORE" "$BENCH_AFTER"; do
    if [ ! -x "$b" ]; then
        cat >>"$LOG" <<EOF

BLOCKED: missing benchmark binary $b. Run paper_coz/build_sqlite_case_study.sh
on EdLab first.
EOF
        printf 'BLOCKED: missing %s. See %s\n' "$b" "$LOG"
        exit 3
    fi
done

HEADER='benchmark,variant,threads,inserts_per_thread,repetition,seconds,inserts_per_second,bench_notes,'"$EDLAB_CSV_HEADER_SUFFIX"
printf '%s\n' "$HEADER" > "$CSV"

run_one() {
    local variant="$1" bin="$2" threads="$3" rep="$4"
    edlab_taskset_for "$threads"
    local cmd=(${EDLAB_TASKSET_CMD[@]+"${EDLAB_TASKSET_CMD[@]}"} "$bin"
        --threads "$threads" --inserts "$INSERTS")
    local out
    if ! out="$("${cmd[@]}" 2>>"$LOG")"; then
        printf '[fail] variant=%s threads=%s rep=%s\n' "$variant" "$threads" "$rep" >> "$LOG"
        return
    fi
    local seconds ips
    seconds="$(printf '%s\n' "$out" | awk '/^KV seconds=/ {sub(/^KV seconds=/,""); print; exit}')"
    ips="$(printf '%s\n' "$out" | awk '/^KV inserts_per_second=/ {sub(/^KV inserts_per_second=/,""); print; exit}')"

    local bench_notes="variant=$variant threads=$threads inserts=$INSERTS"
    local prefix
    prefix=$(
        edlab_csv_quote "sqlite_before_after"; printf ','
        edlab_csv_quote "$variant"; printf ','
        edlab_csv_quote "$threads"; printf ','
        edlab_csv_quote "$INSERTS"; printf ','
        edlab_csv_quote "$rep"; printf ','
        edlab_csv_quote "$seconds"; printf ','
        edlab_csv_quote "$ips"; printf ','
        edlab_csv_quote "$bench_notes"
    )
    edlab_append_metadata_to_row "$prefix" \
        "sqlite_before_after" "$EDLAB_PINNING" "$CFLAGS_LABEL" "$bench_notes" >> "$CSV"
    printf 'variant=%s threads=%s rep=%s seconds=%s ips=%s\n' \
        "$variant" "$threads" "$rep" "$seconds" "$ips"
}

for threads in $THREADS_LIST; do
    for rep in $(seq 1 "$REPS"); do
        run_one "before" "$BENCH_BEFORE" "$threads" "$rep"
        run_one "after"  "$BENCH_AFTER"  "$threads" "$rep"
    done
done

printf 'CSV: %s\n' "$CSV"
printf 'Log: %s\n' "$LOG"
printf 'Next: python3 paper_coz/analyze_coz_sqlite.py\n'
