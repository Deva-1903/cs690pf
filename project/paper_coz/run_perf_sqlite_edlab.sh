#!/usr/bin/env bash
# Paper 1 -- conventional profiler comparison: run perf record/report on the
# before-fix SQLite benchmark. EdLab-only.
#
# perf may be blocked on EdLab (no /proc/sys/kernel/perf_event_paranoid
# write access; possibly no perf at all). On any failure we save the exact
# error to data/coz/perf_sqlite_blocked_reason.txt; the verifier reports
# "perf unavailable" instead of "missing".
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
EDLAB_REPO_ROOT="$ROOT"
# shellcheck disable=SC1091
source "$ROOT/scripts/edlab_guard.sh"
edlab_require_or_exit "paper1_perf_sqlite"

OUT_DIR="$ROOT/data/coz"
mkdir -p "$OUT_DIR"
PERF_DATA="$OUT_DIR/perf_sqlite_before.data"
PERF_REPORT="$OUT_DIR/perf_sqlite_before_report.txt"
PERF_SUMMARY="$OUT_DIR/perf_sqlite_before_summary.txt"
PERF_BLOCKED="$OUT_DIR/perf_sqlite_blocked_reason.txt"
LOG="$OUT_DIR/perf_sqlite_run_log.txt"

BENCH="${BENCH:-$SCRIPT_DIR/sqlite_case_study/sqlite_threadtest_coz_before}"
THREADS="${THREADS:-4}"
INSERTS="${INSERTS:-5000}"
PERF_DURATION="${PERF_DURATION:-30}"   # bench wall-seconds for perf record

{
    printf '=== run_perf_sqlite_edlab.sh ===\n'
    edlab_run_metadata_block
    printf 'bench=%s\n' "$BENCH"
    printf 'threads=%s inserts=%s perf_duration=%s\n' "$THREADS" "$INSERTS" "$PERF_DURATION"
} > "$LOG"

if [ ! -x "$BENCH" ]; then
    msg="bench binary missing at $BENCH; run paper_coz/build_sqlite_case_study.sh on EdLab first"
    printf '%s\n' "$msg" | tee -a "$LOG" "$PERF_BLOCKED"
    printf 'BLOCKED: %s\n' "$msg"
    exit 3
fi

if ! command -v perf >/dev/null 2>&1; then
    printf 'perf binary not found in PATH on host=%s\n' "$(hostname)" \
        | tee -a "$LOG" "$PERF_BLOCKED"
    printf 'BLOCKED_PERF_UNAVAILABLE\n'
    exit 0
fi

# Try to record. We use call-graph fp because we built with -fno-omit-frame-pointer.
edlab_taskset_for "$THREADS"
RECORD_CMD=(${EDLAB_TASKSET_CMD[@]+"${EDLAB_TASKSET_CMD[@]}"} \
    perf record -F 999 -g --call-graph fp \
    -o "$PERF_DATA" -- \
    "$BENCH" --threads "$THREADS" --inserts "$INSERTS" \
             --duration "$PERF_DURATION")

printf 'perf record: %s\n' "${RECORD_CMD[*]}" | tee -a "$LOG"
RECORD_OUT="$("${RECORD_CMD[@]}" 2>&1)"
RECORD_RC=$?
printf '%s\n' "$RECORD_OUT" >> "$LOG"

if [ "$RECORD_RC" -ne 0 ] || [ ! -s "$PERF_DATA" ]; then
    printf 'perf record failed: rc=%s\n' "$RECORD_RC" | tee -a "$LOG"
    {
        printf 'host=%s\n' "$(hostname)"
        printf 'rc=%s\n' "$RECORD_RC"
        printf 'cmd=%s\n' "${RECORD_CMD[*]}"
        printf 'output:\n%s\n' "$RECORD_OUT"
    } > "$PERF_BLOCKED"
    printf 'BLOCKED_PERF_RECORD_FAILED: see %s\n' "$PERF_BLOCKED"
    exit 0
fi

# Generate a textual report and a top-N summary.
perf report --stdio -i "$PERF_DATA" > "$PERF_REPORT" 2>>"$LOG" || {
    printf 'perf report failed; data file present at %s\n' "$PERF_DATA" | tee -a "$LOG"
}
perf report --stdio --no-children --sort=dso,symbol -i "$PERF_DATA" 2>>"$LOG" \
    | head -n 80 > "$PERF_SUMMARY" || true

{
    printf '\n=== summary ===\n'
    printf 'perf_data=%s\n' "$PERF_DATA"
    printf 'perf_report=%s\n' "$PERF_REPORT"
    printf 'perf_summary=%s\n' "$PERF_SUMMARY"
    printf 'data_bytes=%s\n' "$(wc -c < "$PERF_DATA" 2>/dev/null || echo 0)"
} | tee -a "$LOG"

printf 'PERF_OK: %s\n' "$PERF_REPORT"
exit 0
