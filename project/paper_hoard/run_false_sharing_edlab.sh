#!/usr/bin/env bash
# Paper 2 (Hoard) -- EdLab runner for false-sharing benchmark.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
EDLAB_REPO_ROOT="$ROOT"
# shellcheck disable=SC1091
source "$ROOT/scripts/edlab_guard.sh"
# shellcheck disable=SC1091
source "$SCRIPT_DIR/metadata.sh"
edlab_require_or_exit "paper2_false_sharing"

OUT_DIR="$ROOT/data/hoard"
PLOT_DIR="$ROOT/plots/hoard"
mkdir -p "$OUT_DIR" "$PLOT_DIR"
CSV="$OUT_DIR/false_sharing.csv"
LOG="$OUT_DIR/false_sharing_run_log.txt"
BIN="$SCRIPT_DIR/false_sharing_bench"

REPS="${REPS:-30}"
THREADS_LIST_RAW="${THREADS_LIST:-1 2 4 8 16}"
THREADS_LIST="$(edlab_cap_threads_list "$THREADS_LIST_RAW")"
ITERATIONS="${ITERATIONS:-50000000}"
VARIANTS="${VARIANTS:-false_shared padded local_reduce}"
CACHE_LINE="${CACHE_LINE:-64}"
CFLAGS_LABEL="${CFLAGS_LABEL:-${CXXFLAGS:--O2 -std=c++17 -pthread -Wall -Wextra}}"

if [ ! -x "$BIN" ]; then
    make -C "$SCRIPT_DIR" false_sharing_bench >>"$LOG" 2>&1 || {
        printf 'failed to build false_sharing_bench; see %s\n' "$LOG"; exit 1
    }
fi

HEADER='benchmark,variant,threads,iterations,repetition,seconds,ops_per_second,bench_notes,'"$EDLAB_CSV_HEADER_SUFFIX"
printf '%s\n' "$HEADER" > "$CSV"

{
    printf 'paper2 false_sharing_edlab run\n'
    edlab_run_metadata_block
    printf 'reps=%s threads=%s (raw=%s, capped to num_cpus=%s) iterations=%s variants=%s\n' \
        "$REPS" "$THREADS_LIST" "$THREADS_LIST_RAW" "$EDLAB_NUM_CPUS" "$ITERATIONS" "$VARIANTS"
} > "$LOG"

run_one() {
    local variant="$1" threads="$2" rep="$3"
    edlab_taskset_for "$threads"
    local cmd=(${EDLAB_TASKSET_CMD[@]+"${EDLAB_TASKSET_CMD[@]}"} "$BIN"
        --variant "$variant" --threads "$threads"
        --iterations "$ITERATIONS" --repetition "$rep"
        --cache-line "$CACHE_LINE"
        --notes "cpu_pin=$EDLAB_PINNING")
    hoard_run_with_preload "" "${cmd[@]}"
    if [ "$HOARD_RUN_EXIT" -ne 0 ]; then
        printf '[fail] variant=%s threads=%s rep=%s exit=%s\n%s\n' \
            "$variant" "$threads" "$rep" "$HOARD_RUN_EXIT" "$HOARD_RUN_OUTPUT" >> "$LOG"
        return
    fi
    local seconds ops bench_notes
    seconds="$(hoard_extract_kv elapsed_seconds)"
    ops="$(hoard_extract_kv ops_per_second)"
    bench_notes="variant=$variant threads=$threads"

    # Build the bench-specific row prefix WITHOUT a trailing comma; then
    # let edlab_append_metadata_to_row append the metadata trailer.
    local prefix
    prefix=$(
        edlab_csv_quote "false_sharing"; printf ','
        edlab_csv_quote "$variant"; printf ','
        edlab_csv_quote "$threads"; printf ','
        edlab_csv_quote "$ITERATIONS"; printf ','
        edlab_csv_quote "$rep"; printf ','
        edlab_csv_quote "$seconds"; printf ','
        edlab_csv_quote "$ops"; printf ','
        edlab_csv_quote "$bench_notes"
    )
    edlab_append_metadata_to_row "$prefix" \
        "false_sharing" "$EDLAB_PINNING" "$CFLAGS_LABEL" "$bench_notes" >> "$CSV"
    printf 'variant=%s threads=%s rep=%s seconds=%s ops=%s\n' \
        "$variant" "$threads" "$rep" "$seconds" "$ops"
}

for variant in $VARIANTS; do
    for threads in $THREADS_LIST; do
        for rep in $(seq 1 "$REPS"); do
            run_one "$variant" "$threads" "$rep"
        done
    done
done

printf 'CSV: %s\n' "$CSV"
printf 'Log: %s\n' "$LOG"
printf 'Next: python3 paper_hoard/analyze_hoard.py && python3 paper_hoard/verify_edlab_outputs.py\n'
