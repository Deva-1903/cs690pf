#!/usr/bin/env bash
# Paper 1 (Coz) -- EdLab runner for sqlite_like_indirect_demo.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
EDLAB_REPO_ROOT="$ROOT"
# shellcheck disable=SC1091
source "$ROOT/scripts/edlab_guard.sh"
edlab_require_or_exit "paper1_sqlite_like"

OUT_DIR="$ROOT/data/coz/mini"
PLOT_DIR="$ROOT/plots/coz/mini"
mkdir -p "$OUT_DIR" "$PLOT_DIR"
CSV="$OUT_DIR/sqlite_like_runs.csv"
LOG="$OUT_DIR/sqlite_like_run_log.txt"
BIN="$SCRIPT_DIR/sqlite_like_indirect_demo"

REPS="${REPS:-30}"
SPEEDUPS="${SPEEDUPS:-0 5 10 15 20 25 50 75 100}"
THREADS_LIST_RAW="${THREADS_LIST:-1 2 4 8 16}"
THREADS_LIST="$(edlab_cap_threads_list "$THREADS_LIST_RAW")"
OPS_PER_THREAD="${OPS_PER_THREAD:-3000}"
TARGETS="${TARGETS:-mem_size_like mutex_leave_like cache_fetch_like}"
CFLAGS_LABEL="${CFLAGS_LABEL:-${CXXFLAGS:--std=c++17 -O2 -g -fno-omit-frame-pointer -pthread}}"

if [ ! -x "$BIN" ]; then
    make -C "$SCRIPT_DIR" sqlite_like_indirect_demo 2>&1 | tee -a "$LOG" >/dev/null || {
        printf 'failed to build sqlite_like_indirect_demo; see %s\n' "$LOG"
        exit 1
    }
fi

HEADER='benchmark,mode,target,speedup_percent,repetition,threads,operations_per_thread,real_seconds,inserted_delay_seconds,effective_seconds,progress_count,progress_per_second,indirect_calls,bench_notes,'"$EDLAB_CSV_HEADER_SUFFIX"
printf '%s\n' "$HEADER" > "$CSV"

{
    printf 'paper1 sqlite_like_edlab run\n'
    edlab_run_metadata_block
    printf 'reps=%s speedups=%s threads=%s (raw=%s, capped to num_cpus=%s) ops=%s targets=%s\n' \
        "$REPS" "$SPEEDUPS" "$THREADS_LIST" "$THREADS_LIST_RAW" "$EDLAB_NUM_CPUS" "$OPS_PER_THREAD" "$TARGETS"
} > "$LOG"

run_capture() {
    local mode="$1" target="$2" speedup="$3" rep="$4" threads="$5" notes="$6"
    edlab_taskset_for "$threads"
    local cmd=(${EDLAB_TASKSET_CMD[@]+"${EDLAB_TASKSET_CMD[@]}"} "$BIN"
        --mode "$mode" --target "${target:-none}" --speedup-percent "$speedup"
        --threads "$threads" --operations-per-thread "$OPS_PER_THREAD"
        --repetition "$rep" --notes "$notes")
    local out
    out="$("${cmd[@]}" 2>>"$LOG")" || {
        printf '[fail] mode=%s target=%s sp=%s rep=%s threads=%s\n' "$mode" "$target" "$speedup" "$rep" "$threads" >> "$LOG"
        return
    }
    local row
    row="$(printf '%s\n' "$out" | awk -F, 'BEGIN{OFS=","} $1=="ROW" { $1=""; sub(/^,/, ""); print; exit }')"
    if [ -z "$row" ]; then return; fi
    edlab_append_metadata_to_row "$row" \
        "$mode" "$EDLAB_PINNING" "$CFLAGS_LABEL" "$notes" >> "$CSV"
}

for threads in $THREADS_LIST; do
    for rep in $(seq 1 "$REPS"); do
        run_capture baseline_indirect "" 0 "$rep" "$threads" "mode=baseline_indirect"
        run_capture conventional_profile "" 0 "$rep" "$threads" "mode=conventional"
    done
    for target in $TARGETS; do
        for sp in $SPEEDUPS; do
            for rep in $(seq 1 "$REPS"); do
                run_capture causal "$target" "$sp" "$rep" "$threads" "target=$target speedup=$sp"
            done
        done
    done
    for rep in $(seq 1 "$REPS"); do
        run_capture actual_direct "" 0 "$rep" "$threads" "direct_calls"
    done
done

printf 'CSV: %s\n' "$CSV"
printf 'Log: %s\n' "$LOG"
