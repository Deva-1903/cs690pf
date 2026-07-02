#!/usr/bin/env bash
# Paper 1 (Coz) -- EdLab runner for critical_path_demo.
# Refuses to collect data off EdLab unless ALLOW_NON_EDLAB=1.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
EDLAB_REPO_ROOT="$ROOT"
# shellcheck disable=SC1091
source "$ROOT/scripts/edlab_guard.sh"
edlab_require_or_exit "paper1_critical_path"

OUT_DIR="$ROOT/data/coz/mini"
PLOT_DIR="$ROOT/plots/coz/mini"
mkdir -p "$OUT_DIR" "$PLOT_DIR"
CSV="$OUT_DIR/critical_path_runs.csv"
LOG="$OUT_DIR/critical_path_run_log.txt"
BIN="$SCRIPT_DIR/critical_path_demo"

REPS="${REPS:-30}"
SPEEDUPS="${SPEEDUPS:-0 5 10 15 20 25 50 75 100}"
ITERATIONS="${ITERATIONS:-500}"
THREADS="${THREADS:-2}"
TARGETS="${TARGETS:-region_a region_b}"
ACTUAL_SPEEDUPS="${ACTUAL_SPEEDUPS:-25 50 75}"
CFLAGS_LABEL="${CFLAGS_LABEL:-${CXXFLAGS:--std=c++17 -O2 -g -fno-omit-frame-pointer -pthread}}"

if [ ! -x "$BIN" ]; then
    make -C "$SCRIPT_DIR" critical_path_demo 2>&1 | tee -a "$LOG" >/dev/null || {
        printf 'failed to build critical_path_demo; see %s\n' "$LOG"
        exit 1
    }
fi

HEADER='benchmark,mode,target,speedup_percent,repetition,iterations,threads,region_a_seconds,region_b_seconds,real_seconds,inserted_delay_seconds,effective_seconds,progress_count,progress_per_second,bench_notes,'"$EDLAB_CSV_HEADER_SUFFIX"
printf '%s\n' "$HEADER" > "$CSV"

{
    printf 'paper1 critical_path_edlab run\n'
    edlab_run_metadata_block
    printf 'reps=%s speedups=%s iterations=%s threads=%s targets=%s\n' \
        "$REPS" "$SPEEDUPS" "$ITERATIONS" "$THREADS" "$TARGETS"
} > "$LOG"

# Run a single configuration. The C++ binary writes one ROW,... line on stdout
# with bench-specific columns; we re-quote the bench_notes field and append
# the EdLab metadata trailer.
run_capture() {
    local mode="$1" target="$2" speedup="$3" rep="$4" notes="$5"
    edlab_taskset_for "$THREADS"
    local cmd=(${EDLAB_TASKSET_CMD[@]+"${EDLAB_TASKSET_CMD[@]}"} "$BIN"
        --mode "$mode" --target "${target:-none}" --speedup-percent "$speedup"
        --iterations "$ITERATIONS" --threads "$THREADS"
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

# Baseline + conventional rows.
for rep in $(seq 1 "$REPS"); do
    for mode in baseline conventional; do
        run_capture "$mode" "" 0 "$rep" "mode=$mode"
    done
done

# Causal experiments (must include 0% baseline per target).
for target in $TARGETS; do
    for sp in $SPEEDUPS; do
        for rep in $(seq 1 "$REPS"); do
            run_capture "causal" "$target" "$sp" "$rep" "target=$target speedup=$sp"
        done
    done
done

# Actual physical-shrink experiments.
for target in $TARGETS; do
    for sp in $ACTUAL_SPEEDUPS; do
        for rep in $(seq 1 "$REPS"); do
            run_capture "actual" "$target" "$sp" "$rep" "actual_shrink=$sp"
        done
    done
done

printf 'CSV: %s\n' "$CSV"
printf 'Log: %s\n' "$LOG"
printf 'Next: python3 paper_coz/analyze_coz.py && python3 paper_coz/verify_edlab_outputs.py\n'
