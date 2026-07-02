#!/usr/bin/env bash
# Paper 1 (Coz) -- EdLab runner for pipeline_demo.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
EDLAB_REPO_ROOT="$ROOT"
# shellcheck disable=SC1091
source "$ROOT/scripts/edlab_guard.sh"
edlab_require_or_exit "paper1_pipeline"

OUT_DIR="$ROOT/data/coz/mini"
PLOT_DIR="$ROOT/plots/coz/mini"
mkdir -p "$OUT_DIR" "$PLOT_DIR"
CSV="$OUT_DIR/pipeline_runs.csv"
LOG="$OUT_DIR/pipeline_run_log.txt"
BIN="$SCRIPT_DIR/pipeline_demo"

REPS="${REPS:-30}"
SPEEDUPS="${SPEEDUPS:-0 5 10 15 20 25 50 75 100}"
ITEMS="${ITEMS:-400}"
W1="${W1:-1}"; W2="${W2:-1}"; W3="${W3:-1}"; W4="${W4:-1}"
TARGETS="${TARGETS:-stage_1 stage_2 stage_3 stage_4}"
CFLAGS_LABEL="${CFLAGS_LABEL:-${CXXFLAGS:--std=c++17 -O2 -g -fno-omit-frame-pointer -pthread}}"

if [ ! -x "$BIN" ]; then
    make -C "$SCRIPT_DIR" pipeline_demo 2>&1 | tee -a "$LOG" >/dev/null || {
        printf 'failed to build pipeline_demo; see %s\n' "$LOG"
        exit 1
    }
fi

HEADER='benchmark,mode,target,speedup_percent,repetition,items,workers_stage1,workers_stage2,workers_stage3,workers_stage4,real_seconds,inserted_delay_seconds,effective_seconds,progress_count,progress_per_second,bench_notes,'"$EDLAB_CSV_HEADER_SUFFIX"
printf '%s\n' "$HEADER" > "$CSV"

{
    printf 'paper1 pipeline_edlab run\n'
    edlab_run_metadata_block
    printf 'reps=%s speedups=%s items=%s workers=%s/%s/%s/%s targets=%s\n' \
        "$REPS" "$SPEEDUPS" "$ITEMS" "$W1" "$W2" "$W3" "$W4" "$TARGETS"
} > "$LOG"

run_capture() {
    local mode="$1" target="$2" speedup="$3" rep="$4" w1="$5" w2="$6" w3="$7" w4="$8" notes="$9"
    local total_threads=$((w1 + w2 + w3 + w4))
    edlab_taskset_for "$total_threads"
    local cmd=(${EDLAB_TASKSET_CMD[@]+"${EDLAB_TASKSET_CMD[@]}"} "$BIN"
        --mode "$mode" --target "${target:-none}" --speedup-percent "$speedup"
        --items "$ITEMS"
        --workers-stage1 "$w1" --workers-stage2 "$w2"
        --workers-stage3 "$w3" --workers-stage4 "$w4"
        --repetition "$rep" --notes "$notes")
    local out
    out="$("${cmd[@]}" 2>>"$LOG")" || {
        printf '[fail] mode=%s target=%s sp=%s rep=%s\n' "$mode" "$target" "$speedup" "$rep" >> "$LOG"
        return
    }
    local row
    row="$(printf '%s\n' "$out" | awk -F, 'BEGIN{OFS=","} $1=="ROW" { $1=""; sub(/^,/, ""); print; exit }')"
    if [ -z "$row" ]; then return; fi
    edlab_append_metadata_to_row "$row" \
        "$mode" "$EDLAB_PINNING" "$CFLAGS_LABEL" "$notes" >> "$CSV"
}

# Baseline.
for rep in $(seq 1 "$REPS"); do
    run_capture baseline "" 0 "$rep" "$W1" "$W2" "$W3" "$W4" "mode=baseline"
done

# Causal profile.
for target in $TARGETS; do
    for sp in $SPEEDUPS; do
        for rep in $(seq 1 "$REPS"); do
            run_capture causal "$target" "$sp" "$rep" "$W1" "$W2" "$W3" "$W4" "target=$target speedup=$sp"
        done
    done
done

# Actual rebalance: shift one worker from stage_1 to stage_3.
REBALANCE_W1=$(( W1 > 1 ? W1 - 1 : 1 ))
REBALANCE_W3=$(( W3 + 1 ))
for rep in $(seq 1 "$REPS"); do
    run_capture actual_rebalance stage_3 0 "$rep" "$REBALANCE_W1" "$W2" "$REBALANCE_W3" "$W4" "rebalance=stage1_to_stage3"
done

printf 'CSV: %s\n' "$CSV"
printf 'Log: %s\n' "$LOG"
