#!/usr/bin/env bash
# Paper 2 (Hoard) -- EdLab runner for mini Hoard simulation. Conceptual
# reproduction; not a real allocator measurement.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
EDLAB_REPO_ROOT="$ROOT"
# shellcheck disable=SC1091
source "$ROOT/scripts/edlab_guard.sh"
# shellcheck disable=SC1091
source "$SCRIPT_DIR/metadata.sh"
edlab_require_or_exit "paper2_mini_hoard_sim"

OUT_DIR="$ROOT/data/hoard"
PLOT_DIR="$ROOT/plots/hoard"
mkdir -p "$OUT_DIR" "$PLOT_DIR"
CSV="$OUT_DIR/mini_hoard_sim.csv"
LOG="$OUT_DIR/mini_hoard_sim_run_log.txt"
BIN="$SCRIPT_DIR/mini_hoard_sim"

REPS="${REPS:-30}"
PROCESSORS_LIST_RAW="${PROCESSORS_LIST:-${THREADS_LIST:-1 2 4 8 16}}"
PROCESSORS_LIST="$(edlab_cap_threads_list "$PROCESSORS_LIST_RAW")"
STEPS="${STEPS:-20000}"
OBJECTS_PER_STEP="${OBJECTS_PER_STEP:-8}"
OBJECT_SIZE="${OBJECT_SIZE:-64}"
SUPERBLOCK_SIZE="${SUPERBLOCK_SIZE:-4096}"
THRESHOLD="${THRESHOLD:-0.25}"
STRATEGIES="${STRATEGIES:-serial_single_heap pure_private_heaps private_heaps_ownership private_heaps_threshold hoard_like}"
PATTERNS="${PATTERNS:-same_thread producer_consumer ring_transfer}"
CFLAGS_LABEL="${CFLAGS_LABEL:-${CXXFLAGS:--O2 -std=c++17 -pthread -Wall -Wextra}}"

if [ ! -x "$BIN" ]; then
    make -C "$SCRIPT_DIR" mini_hoard_sim >>"$LOG" 2>&1 || {
        printf 'failed to build mini_hoard_sim; see %s\n' "$LOG"; exit 1
    }
fi

HEADER='benchmark,strategy,pattern,processors,steps,objects_per_step,object_size,superblock_size,threshold,repetition,max_live_bytes,max_allocated_bytes,max_blowup,final_blowup,bench_notes,'"$EDLAB_CSV_HEADER_SUFFIX"
printf '%s\n' "$HEADER" > "$CSV"

{
    printf 'paper2 mini_hoard_sim_edlab run (SIMULATION; not real allocator)\n'
    edlab_run_metadata_block
    printf 'reps=%s procs=%s steps=%s strategies=%s patterns=%s\n' \
        "$REPS" "$PROCESSORS_LIST" "$STEPS" "$STRATEGIES" "$PATTERNS"
} > "$LOG"

run_one() {
    local strategy="$1" pattern="$2" procs="$3" rep="$4"
    local cmd=("$BIN"
        --strategy "$strategy" --pattern "$pattern"
        --processors "$procs" --steps "$STEPS"
        --objects-per-step "$OBJECTS_PER_STEP"
        --object-size "$OBJECT_SIZE"
        --superblock-size "$SUPERBLOCK_SIZE"
        --threshold "$THRESHOLD"
        --repetition "$rep")
    hoard_run_with_preload "" "${cmd[@]}"
    if [ "$HOARD_RUN_EXIT" -ne 0 ]; then
        printf '[fail] strategy=%s pattern=%s procs=%s rep=%s\n%s\n' \
            "$strategy" "$pattern" "$procs" "$rep" "$HOARD_RUN_OUTPUT" >> "$LOG"
        return
    fi
    local mlb mab mxb fb bench_notes
    mlb="$(hoard_extract_kv max_live_bytes)"
    mab="$(hoard_extract_kv max_allocated_bytes)"
    mxb="$(hoard_extract_kv max_blowup)"
    fb="$(hoard_extract_kv final_blowup)"
    bench_notes="strategy=$strategy pattern=$pattern processors=$procs (SIMULATION)"

    local prefix
    prefix=$(
        edlab_csv_quote "mini_hoard_sim"; printf ','
        edlab_csv_quote "$strategy"; printf ','
        edlab_csv_quote "$pattern"; printf ','
        edlab_csv_quote "$procs"; printf ','
        edlab_csv_quote "$STEPS"; printf ','
        edlab_csv_quote "$OBJECTS_PER_STEP"; printf ','
        edlab_csv_quote "$OBJECT_SIZE"; printf ','
        edlab_csv_quote "$SUPERBLOCK_SIZE"; printf ','
        edlab_csv_quote "$THRESHOLD"; printf ','
        edlab_csv_quote "$rep"; printf ','
        edlab_csv_quote "$mlb"; printf ','
        edlab_csv_quote "$mab"; printf ','
        edlab_csv_quote "$mxb"; printf ','
        edlab_csv_quote "$fb"; printf ','
        edlab_csv_quote "$bench_notes"
    )
    edlab_append_metadata_to_row "$prefix" \
        "mini_hoard_sim" "none" "$CFLAGS_LABEL" "$bench_notes" >> "$CSV"
    printf 'strategy=%s pattern=%s procs=%s rep=%s max_blowup=%s final_blowup=%s\n' \
        "$strategy" "$pattern" "$procs" "$rep" "$mxb" "$fb"
}

for strategy in $STRATEGIES; do
    for pattern in $PATTERNS; do
        for procs in $PROCESSORS_LIST; do
            for rep in $(seq 1 "$REPS"); do
                run_one "$strategy" "$pattern" "$procs" "$rep"
            done
        done
    done
done

printf 'CSV: %s\n' "$CSV"
printf 'Log: %s\n' "$LOG"
