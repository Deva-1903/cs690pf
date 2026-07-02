#!/usr/bin/env bash
# Top-level driver for all three papers.
#
# Defaults: RUN_PAPER1=1 RUN_PAPER2=1 RUN_PAPER3=0 (Paper 3 is expensive and
# usually already has data; opt in with RUN_PAPER3=1).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
EDLAB_REPO_ROOT="$ROOT"
# shellcheck disable=SC1091
source "$ROOT/scripts/edlab_guard.sh"
edlab_require_or_exit "all_papers"

RUN_PAPER1="${RUN_PAPER1:-1}"
RUN_PAPER2="${RUN_PAPER2:-1}"
RUN_PAPER3="${RUN_PAPER3:-0}"

LOG_DIR="$ROOT/data/logs"
mkdir -p "$LOG_DIR"
SESSION_LOG="$LOG_DIR/all_papers_$(date '+%Y%m%dT%H%M%S').log"

printf '=== run_all_final_edlab.sh ===\n' | tee "$SESSION_LOG"
edlab_run_metadata_block | tee -a "$SESSION_LOG"
printf 'RUN_PAPER1=%s RUN_PAPER2=%s RUN_PAPER3=%s\n' \
    "$RUN_PAPER1" "$RUN_PAPER2" "$RUN_PAPER3" | tee -a "$SESSION_LOG"

"$ROOT/scripts/collect_hardware_metadata.sh" || true

p1_status="skipped"
p2_status="skipped"
p3_status="skipped"

run_paper() {
    local label="$1" runner="$2"
    printf '\n========== %s ==========\n' "$label" | tee -a "$SESSION_LOG"
    if "$runner" 2>&1 | tee -a "$SESSION_LOG"; then
        return 0
    fi
    return 1
}

if [ "$RUN_PAPER1" = "1" ]; then
    if run_paper "Paper 1 (Coz SQLite)" "$ROOT/scripts/run_all_paper1_edlab.sh"; then
        p1_status="completed"
    else
        p1_status="failed"
    fi
fi

if [ "$RUN_PAPER2" = "1" ]; then
    if run_paper "Paper 2 (Hoard)" "$ROOT/scripts/run_all_paper2_edlab.sh"; then
        p2_status="completed"
    else
        p2_status="failed"
    fi
fi

if [ "$RUN_PAPER3" = "1" ]; then
    if run_paper "Paper 3 (Mytkowicz)" "$ROOT/scripts/run_all_paper3_edlab.sh"; then
        p3_status="completed"
    else
        p3_status="failed"
    fi
fi

# Re-run the verifiers to print the final status without re-running experiments.
printf '\n========== Final verifier summary ==========\n' | tee -a "$SESSION_LOG"
if [ "$RUN_PAPER1" = "1" ]; then
    printf '\n--- Paper 1 ---\n' | tee -a "$SESSION_LOG"
    python3 "$ROOT/paper_coz/verify_edlab_outputs.py" 2>&1 | tee -a "$SESSION_LOG" || true
    printf 'findings: %s\n' "$ROOT/data/coz/coz_findings.txt"
fi
if [ "$RUN_PAPER2" = "1" ]; then
    printf '\n--- Paper 2 ---\n' | tee -a "$SESSION_LOG"
    python3 "$ROOT/paper_hoard/verify_edlab_outputs.py" 2>&1 | tee -a "$SESSION_LOG" || true
    printf 'findings: %s\n' "$ROOT/data/hoard/hoard_findings.txt"
fi
if [ "$RUN_PAPER3" = "1" ]; then
    printf '\n--- Paper 3 ---\n' | tee -a "$SESSION_LOG"
    python3 "$ROOT/paper_mytkowicz/verify_edlab_outputs.py" 2>&1 | tee -a "$SESSION_LOG" || true
fi

printf '\n=== run statuses ===\n' | tee -a "$SESSION_LOG"
printf 'paper1=%s\npaper2=%s\npaper3=%s\nsession_log=%s\n' \
    "$p1_status" "$p2_status" "$p3_status" "$SESSION_LOG" | tee -a "$SESSION_LOG"
