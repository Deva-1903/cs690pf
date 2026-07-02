#!/usr/bin/env bash
# Paper 2 (Hoard) -- EdLab runner for producer/consumer blowup benchmark.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
EDLAB_REPO_ROOT="$ROOT"
# shellcheck disable=SC1091
source "$ROOT/scripts/edlab_guard.sh"
# shellcheck disable=SC1091
source "$SCRIPT_DIR/metadata.sh"
edlab_require_or_exit "paper2_producer_consumer_blowup"

OUT_DIR="$ROOT/data/hoard"
PLOT_DIR="$ROOT/plots/hoard"
mkdir -p "$OUT_DIR" "$PLOT_DIR"
CSV="$OUT_DIR/producer_consumer_blowup.csv"
LOG="$OUT_DIR/producer_consumer_blowup_run_log.txt"
BIN="$SCRIPT_DIR/producer_consumer_blowup_bench"

REPS="${REPS:-30}"
THREADS_LIST_RAW="${THREADS_LIST:-2 4 8 16}"
THREADS_LIST="$(edlab_cap_threads_list "$THREADS_LIST_RAW")"
OPS_PER_THREAD="${OPS_PER_THREAD:-100000}"
OBJECT_SIZES="${OBJECT_SIZES:-64 256 1024}"
BATCH_SIZE="${BATCH_SIZE:-32}"
QUEUE_CAPACITY="${QUEUE_CAPACITY:-4096}"
VARIANTS="${VARIANTS:-same_thread producer_consumer ring_transfer}"
CFLAGS_LABEL="${CFLAGS_LABEL:-${CXXFLAGS:--O2 -std=c++17 -pthread -Wall -Wextra}}"

if [ ! -x "$BIN" ]; then
    make -C "$SCRIPT_DIR" producer_consumer_blowup_bench >>"$LOG" 2>&1 || {
        printf 'failed to build producer_consumer_blowup_bench; see %s\n' "$LOG"; exit 1
    }
fi

hoard_discover_allocators "$ROOT"

HEADER='benchmark,variant,allocator,threads,object_size,batch_size,ops_per_thread,queue_capacity,repetition,seconds,ops_per_second,peak_rss_kb,ld_preload,bench_notes,'"$EDLAB_CSV_HEADER_SUFFIX"
printf '%s\n' "$HEADER" > "$CSV"

{
    printf 'paper2 producer_consumer_blowup_edlab run\n'
    edlab_run_metadata_block
    printf 'reps=%s threads=%s (raw=%s, num_cpus=%s) sizes=%s variants=%s allocators=%s\n' \
        "$REPS" "$THREADS_LIST" "$THREADS_LIST_RAW" "$EDLAB_NUM_CPUS" "$OBJECT_SIZES" "$VARIANTS" "${HOARD_ALLOC_NAMES[*]}"
} > "$LOG"

run_one() {
    local variant="$1" alloc="$2" preload="$3" threads="$4" size="$5" rep="$6"
    if [ "$variant" != "same_thread" ] && [ "$threads" -lt 2 ]; then return 0; fi
    edlab_taskset_for "$threads"
    local cmd=(${EDLAB_TASKSET_CMD[@]+"${EDLAB_TASKSET_CMD[@]}"} "$BIN"
        --variant "$variant" --threads "$threads"
        --ops-per-thread "$OPS_PER_THREAD"
        --object-size "$size" --batch-size "$BATCH_SIZE"
        --queue-capacity "$QUEUE_CAPACITY"
        --repetition "$rep"
        --notes "cpu_pin=$EDLAB_PINNING allocator=$alloc")
    hoard_run_with_preload "$preload" "${cmd[@]}"
    if [ "$HOARD_RUN_EXIT" -ne 0 ]; then
        printf '[fail] variant=%s alloc=%s threads=%s size=%s rep=%s\n%s\n' \
            "$variant" "$alloc" "$threads" "$size" "$rep" "$HOARD_RUN_OUTPUT" >> "$LOG"
        return
    fi
    local seconds ops rss bench_notes
    seconds="$(hoard_extract_kv elapsed_seconds)"
    ops="$(hoard_extract_kv ops_per_second)"
    rss="$(hoard_extract_kv peak_rss_kb)"
    [ -z "$rss" ] && rss="-1"
    bench_notes="variant=$variant alloc=$alloc threads=$threads size=$size"

    local prefix
    prefix=$(
        edlab_csv_quote "producer_consumer_blowup"; printf ','
        edlab_csv_quote "$variant"; printf ','
        edlab_csv_quote "$alloc"; printf ','
        edlab_csv_quote "$threads"; printf ','
        edlab_csv_quote "$size"; printf ','
        edlab_csv_quote "$BATCH_SIZE"; printf ','
        edlab_csv_quote "$OPS_PER_THREAD"; printf ','
        edlab_csv_quote "$QUEUE_CAPACITY"; printf ','
        edlab_csv_quote "$rep"; printf ','
        edlab_csv_quote "$seconds"; printf ','
        edlab_csv_quote "$ops"; printf ','
        edlab_csv_quote "$rss"; printf ','
        edlab_csv_quote "$preload"; printf ','
        edlab_csv_quote "$bench_notes"
    )
    edlab_append_metadata_to_row "$prefix" \
        "producer_consumer_blowup" "$EDLAB_PINNING" "$CFLAGS_LABEL" "$bench_notes" >> "$CSV"
    printf 'variant=%s alloc=%s threads=%s size=%s rep=%s peak_rss_kb=%s\n' \
        "$variant" "$alloc" "$threads" "$size" "$rep" "$rss"
}

for idx in "${!HOARD_ALLOC_NAMES[@]}"; do
    alloc="${HOARD_ALLOC_NAMES[$idx]}"
    preload="${HOARD_ALLOC_LIBS[$idx]}"
    for variant in $VARIANTS; do
        for size in $OBJECT_SIZES; do
            for threads in $THREADS_LIST; do
                for rep in $(seq 1 "$REPS"); do
                    run_one "$variant" "$alloc" "$preload" "$threads" "$size" "$rep"
                done
            done
        done
    done
done

printf 'CSV: %s\n' "$CSV"
printf 'Log: %s\n' "$LOG"
